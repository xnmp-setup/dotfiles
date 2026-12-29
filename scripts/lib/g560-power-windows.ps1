# Build and install G560PowerWatch.exe on Windows to sync Logitech G560 speaker
# LEDs with Windows boot/logon, sleep/wake (S3 & Modern Standby), and shutdown.
#
# Reads %LOCALAPPDATA%\g560-lighting\colour (written from WSL by set-theme and
# chezmoi apply: RRGGBB on dark themes, 000000 on light themes) and drives the
# speaker directly via HID++ 2.0 feature 0x8070 with no WSL or PowerShell
# dependency at sleep/shutdown time.
#
# Compiles a tiny Win32 GUI-subsystem .exe using built-in .NET 4 (no console
# flash, no elevation required) and registers a per-user interactive Scheduled
# Task ("G560LightingPower") at logon.
#
# Usage:
#   g560-power-windows.ps1 [-ColourPath <path>] [-InstallOnly] [-Uninstall]
param(
    [string]$ColourPath = (Join-Path $env:LOCALAPPDATA 'g560-lighting\colour'),
    [switch]$InstallOnly,
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'

$InstallDir = Split-Path -Parent $ColourPath
$ExePath = Join-Path $InstallDir 'G560PowerWatch.exe'
$HashPath = Join-Path $InstallDir 'G560PowerWatch.sha256'
$TaskName = 'G560LightingPower'

function Stop-G560Watcher {
    try {
        $ev = [System.Threading.EventWaitHandle]::OpenExisting('Local\G560LightingPowerStop')
        [void]$ev.Set()
        $ev.Dispose()
        Start-Sleep -Milliseconds 300
    } catch { }
    Get-Process -Name 'G560PowerWatch' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}

if ($Uninstall) {
    Stop-G560Watcher
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    if (Test-Path $ExePath) { Remove-Item -Force $ExePath }
    if (Test-Path $HashPath) { Remove-Item -Force $HashPath }
    Write-Output "Uninstalled $TaskName"
    exit 0
}

$CSharpSource = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;

namespace G560PowerWatch {
    sealed class HidppDevice : IDisposable {
        const int ReportLength = 20;      // HID++ long report, ID 0x11
        const byte DeviceIndex = 0xFF;    // direct-attached (non-receiver) device
        const byte SoftwareId = 0x0A;
        const int EffectFixed = 1;
        const int DIGCF_PRESENT = 0x02;
        const int DIGCF_DEVICEINTERFACE = 0x10;
        const string G560VidPid = "vid_046d&pid_0a78";

        [StructLayout(LayoutKind.Sequential)]
        struct SP_DEVICE_INTERFACE_DATA {
            public int cbSize;
            public Guid InterfaceClassGuid;
            public int Flags;
            public IntPtr Reserved;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern SafeFileHandle CreateFile(string name, uint access, uint share,
            IntPtr security, uint disposition, uint flags, IntPtr template);

        [DllImport("hid.dll")]
        static extern void HidD_GetHidGuid(out Guid hidGuid);

        [DllImport("hid.dll")]
        static extern bool HidD_GetPreparsedData(SafeFileHandle device, out IntPtr data);

        [DllImport("hid.dll")]
        static extern bool HidD_FreePreparsedData(IntPtr data);

        [DllImport("hid.dll")]
        static extern int HidP_GetCaps(IntPtr data, [Out] byte[] caps);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr SetupDiGetClassDevs(ref Guid classGuid, string enumerator, IntPtr hwndParent, int flags);

        [DllImport("setupapi.dll", SetLastError = true)]
        static extern bool SetupDiEnumDeviceInterfaces(IntPtr deviceInfoSet, IntPtr deviceInfoData,
            ref Guid interfaceClassGuid, int memberIndex, ref SP_DEVICE_INTERFACE_DATA deviceInterfaceData);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool SetupDiGetDeviceInterfaceDetail(IntPtr deviceInfoSet,
            ref SP_DEVICE_INTERFACE_DATA deviceInterfaceData, IntPtr deviceInterfaceDetailData,
            int deviceInterfaceDetailDataSize, out int requiredSize, IntPtr deviceInfoData);

        [DllImport("setupapi.dll", SetLastError = true)]
        static extern bool SetupDiDestroyDeviceInfoList(IntPtr deviceInfoSet);

        static SafeFileHandle Open(string path, uint access) {
            // share read+write (3), OPEN_EXISTING (3), FILE_FLAG_OVERLAPPED (0x40000000)
            return CreateFile(path, access, 3, IntPtr.Zero, 3, 0x40000000, IntPtr.Zero);
        }

        public static bool IsHidpp(string path) {
            using (var handle = Open(path, 0)) {
                IntPtr data;
                if (handle.IsInvalid || !HidD_GetPreparsedData(handle, out data)) return false;
                try {
                    var caps = new byte[64];
                    HidP_GetCaps(data, caps);
                    return caps[3] == 0xFF
                        && BitConverter.ToUInt16(caps, 4) == ReportLength
                        && BitConverter.ToUInt16(caps, 6) == ReportLength;
                } finally { HidD_FreePreparsedData(data); }
            }
        }

        public static string FindDevicePath() {
            Guid hidGuid;
            HidD_GetHidGuid(out hidGuid);
            IntPtr infoSet = SetupDiGetClassDevs(ref hidGuid, null, IntPtr.Zero, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
            if (infoSet == IntPtr.Zero || infoSet == new IntPtr(-1)) return null;
            try {
                var ifData = new SP_DEVICE_INTERFACE_DATA { cbSize = Marshal.SizeOf(typeof(SP_DEVICE_INTERFACE_DATA)) };
                for (int idx = 0; SetupDiEnumDeviceInterfaces(infoSet, IntPtr.Zero, ref hidGuid, idx, ref ifData); idx++) {
                    int needed;
                    SetupDiGetDeviceInterfaceDetail(infoSet, ref ifData, IntPtr.Zero, 0, out needed, IntPtr.Zero);
                    if (needed <= 4) continue;
                    IntPtr buf = Marshal.AllocHGlobal(needed);
                    try {
                        // SP_DEVICE_INTERFACE_DETAIL_DATAW.cbSize is 8 on 64-bit, 6 on 32-bit
                        Marshal.WriteInt32(buf, IntPtr.Size == 8 ? 8 : 6);
                        if (!SetupDiGetDeviceInterfaceDetail(infoSet, ref ifData, buf, needed, out needed, IntPtr.Zero))
                            continue;
                        string path = Marshal.PtrToStringUni(new IntPtr(buf.ToInt64() + 4));
                        if (string.IsNullOrEmpty(path)) continue;
                        if (path.IndexOf(G560VidPid, StringComparison.OrdinalIgnoreCase) < 0) continue;
                        if (IsHidpp(path)) return path;
                    } finally {
                        Marshal.FreeHGlobal(buf);
                    }
                }
            } finally {
                SetupDiDestroyDeviceInfoList(infoSet);
            }
            return null;
        }

        readonly FileStream stream;

        public HidppDevice(string path) {
            var handle = Open(path, 0xC0000000); // GENERIC_READ | GENERIC_WRITE
            if (handle.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
            stream = new FileStream(handle, FileAccess.ReadWrite, 64, true);
        }

        public byte[] Request(byte feature, int function, byte[] parameters) {
            var message = new byte[ReportLength];
            message[0] = 0x11;
            message[1] = DeviceIndex;
            message[2] = feature;
            message[3] = (byte)((function << 4) | SoftwareId);
            if (parameters != null && parameters.Length > 0) parameters.CopyTo(message, 4);
            var deadline = DateTime.UtcNow.AddSeconds(1);
            if (!stream.WriteAsync(message, 0, message.Length).Wait(1000))
                throw new TimeoutException("write timed out");
            while (true) {
                var reply = new byte[64];
                var read = stream.ReadAsync(reply, 0, reply.Length);
                var left = (int)Math.Max(0, (deadline - DateTime.UtcNow).TotalMilliseconds);
                if (!read.Wait(left))
                    throw new TimeoutException("HID++ read timed out");
                if (reply[0] != 0x11 || reply[1] != DeviceIndex) continue;
                if (reply[2] == 0xFF && reply[3] == feature && reply[4] == message[3])
                    throw new InvalidOperationException("HID++ error " + reply[5].ToString("x2"));
                if (reply[2] == feature && reply[3] == message[3]) {
                    var result = new byte[ReportLength - 4];
                    Array.Copy(reply, 4, result, 0, result.Length);
                    return result;
                }
            }
        }

        public static bool TryParseHex(string raw, out byte[] rgb) {
            rgb = null;
            if (string.IsNullOrWhiteSpace(raw)) return false;
            string s = raw.Trim().TrimStart('#');
            if (s.Length != 6) return false;
            try {
                rgb = new byte[] {
                    Convert.ToByte(s.Substring(0, 2), 16),
                    Convert.ToByte(s.Substring(2, 2), 16),
                    Convert.ToByte(s.Substring(4, 2), 16),
                };
                return true;
            } catch {
                return false;
            }
        }

        public static int ApplyRgb(byte[] rgb) {
            string path = FindDevicePath();
            if (path == null) return 3; // not connected
            using (var dev = new HidppDevice(path)) {
                byte led = dev.Request(0, 0, new byte[] { 0x80, 0x70 })[0]; // root.getFeature(0x8070)
                if (led == 0) return 1;
                int zones = dev.Request(led, 0, null)[0]; // getInfo
                int applied = 0;
                for (int z = 0; z < zones; z++) {
                    int effects = dev.Request(led, 1, new byte[] { (byte)z })[3]; // getZoneInfo
                    for (int e = 0; e < effects; e++) {
                        byte[] info = dev.Request(led, 2, new byte[] { (byte)z, (byte)e }); // getZoneEffectInfo
                        if ((info[2] * 256 + info[3]) != EffectFixed) continue;
                        dev.Request(led, 3, new byte[] { (byte)z, (byte)e, rgb[0], rgb[1], rgb[2] }); // setZoneEffect
                        applied++;
                        break;
                    }
                }
                return applied > 0 ? 0 : 1;
            }
        }

        public void Dispose() { stream.Dispose(); }
    }

    sealed class PowerForm : Form {
        const int WM_QUERYENDSESSION = 0x0011;
        const int WM_ENDSESSION = 0x0016;
        const int WM_POWERBROADCAST = 0x0218;
        const int PBT_APMSUSPEND = 0x0004;
        const int PBT_APMRESUMESUSPEND = 0x0007;
        const int PBT_APMRESUMEAUTOMATIC = 0x0012;
        const int DEVICE_NOTIFY_WINDOW_HANDLE = 0x00000000;

        static readonly byte[] OffRgb = new byte[] { 0, 0, 0 };

        [DllImport("user32.dll", SetLastError = true)]
        static extern IntPtr RegisterSuspendResumeNotification(IntPtr hRecipient, int flags);

        [DllImport("user32.dll", SetLastError = true)]
        static extern bool UnregisterSuspendResumeNotification(IntPtr handle);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool SetProcessShutdownParameters(uint dwLevel, uint dwFlags);

        readonly string colourPath;
        readonly object gate = new object();
        IntPtr suspendReg = IntPtr.Zero;
        DateTime lastOff = DateTime.MinValue;
        DateTime lastResume = DateTime.MinValue;

        public PowerForm(string colourPath) {
            this.colourPath = colourPath;
            Text = "G560LightingPowerWatcher";
            ShowInTaskbar = false;
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            Location = new System.Drawing.Point(-32000, -32000);
            Size = new System.Drawing.Size(1, 1);
            Opacity = 0;

            try {
                SetProcessShutdownParameters(0x3FF, 0);
            } catch { }

            CreateHandle();
            try {
                suspendReg = RegisterSuspendResumeNotification(Handle, DEVICE_NOTIFY_WINDOW_HANDLE);
            } catch { }

            SystemEvents.SessionEnding += OnSessionEnding;
            SystemEvents.PowerModeChanged += OnPowerModeChanged;
        }

        protected override void SetVisibleCore(bool value) {
            base.SetVisibleCore(false);
        }

        void OnSessionEnding(object sender, SessionEndingEventArgs e) {
            HandleOff();
        }

        void OnPowerModeChanged(object sender, PowerModeChangedEventArgs e) {
            if (e.Mode == PowerModes.Suspend) {
                HandleOff();
            } else if (e.Mode == PowerModes.Resume) {
                HandleRestoreAsync(10);
            }
        }

        void HandleOff() {
            lock (gate) {
                var now = DateTime.UtcNow;
                if ((now - lastOff).TotalSeconds < 5.0) return;
                lastOff = now;
            }
            try { HidppDevice.ApplyRgb(OffRgb); } catch { }
        }

        public void HandleRestoreAsync(int waitSec) {
            lock (gate) {
                var now = DateTime.UtcNow;
                if ((now - lastResume).TotalSeconds < 4.0) return;
                lastResume = now;
            }
            ThreadPool.QueueUserWorkItem(_ => {
                var deadline = DateTime.UtcNow.AddSeconds(waitSec);
                while (true) {
                    try {
                        if (!File.Exists(colourPath)) return;
                        byte[] rgb;
                        if (!HidppDevice.TryParseHex(File.ReadAllText(colourPath, Encoding.UTF8), out rgb)) return;
                        int rc = HidppDevice.ApplyRgb(rgb);
                        if (rc == 0) return;
                    } catch { }
                    if (DateTime.UtcNow >= deadline) return;
                    Thread.Sleep(1000);
                }
            });
        }

        protected override void WndProc(ref Message m) {
            if (m.Msg == WM_POWERBROADCAST) {
                int ev = m.WParam.ToInt32();
                if (ev == PBT_APMSUSPEND) {
                    HandleOff();
                } else if (ev == PBT_APMRESUMEAUTOMATIC || ev == PBT_APMRESUMESUSPEND) {
                    HandleRestoreAsync(10);
                }
            } else if (m.Msg == WM_QUERYENDSESSION) {
                HandleOff();
                m.Result = (IntPtr)1;
                return;
            } else if (m.Msg == WM_ENDSESSION) {
                if (m.WParam != IntPtr.Zero) HandleOff();
            }
            base.WndProc(ref m);
        }

        protected override void Dispose(bool disposing) {
            if (disposing) {
                SystemEvents.SessionEnding -= OnSessionEnding;
                SystemEvents.PowerModeChanged -= OnPowerModeChanged;
            }
            if (suspendReg != IntPtr.Zero) {
                UnregisterSuspendResumeNotification(suspendReg);
                suspendReg = IntPtr.Zero;
            }
            base.Dispose(disposing);
        }
    }

    public static class Program {
        [STAThread]
        public static int Main(string[] args) {
            string colourPath = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "g560-lighting",
                "colour"
            );
            string once = null;
            bool replace = false;
            bool noRestore = false;

            for (int i = 0; i < args.Length; i++) {
                if (args[i] == "--colour" && i + 1 < args.Length) { colourPath = args[++i]; }
                else if (args[i] == "--once" && i + 1 < args.Length) { once = args[++i].ToLowerInvariant(); }
                else if (args[i] == "--replace") { replace = true; }
                else if (args[i] == "--no-restore") { noRestore = true; }
            }

            if (once != null) {
                try {
                    if (once == "off") return HidppDevice.ApplyRgb(new byte[] { 0, 0, 0 });
                    if (!File.Exists(colourPath)) return 3;
                    byte[] rgb;
                    if (!HidppDevice.TryParseHex(File.ReadAllText(colourPath, Encoding.UTF8), out rgb)) return 1;
                    return HidppDevice.ApplyRgb(rgb);
                } catch {
                    return 3;
                }
            }

            var stopEvent = new EventWaitHandle(false, EventResetMode.ManualReset, "Local\\G560LightingPowerStop");
            bool createdNew;
            using (var mutex = new Mutex(true, "Local\\G560LightingPowerMutex", out createdNew)) {
                if (!createdNew) {
                    if (!replace) return 0;
                    stopEvent.Set();
                    try {
                        if (!mutex.WaitOne(3000)) return 0;
                    } catch (AbandonedMutexException) { }
                }
                stopEvent.Reset();

                using (var win = new PowerForm(colourPath)) {
                    if (!noRestore) win.HandleRestoreAsync(10);
                    var stopper = new Thread(() => {
                        stopEvent.WaitOne();
                        Application.Exit();
                    }) { IsBackground = true };
                    stopper.Start();
                    Application.Run();
                }
                try { mutex.ReleaseMutex(); } catch { }
            }
            return 0;
        }
    }
}
'@

New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null

$sha = [System.BitConverter]::ToString(
    [System.Security.Cryptography.SHA256]::Create().ComputeHash([System.Text.Encoding]::UTF8.GetBytes($CSharpSource))
).Replace('-', '').ToLowerInvariant()
$existingSha = if (Test-Path $HashPath) { (Get-Content -Raw $HashPath).Trim() } else { '' }

if (-not (Test-Path $ExePath) -or $existingSha -ne $sha) {
    Stop-G560Watcher
    $tmpExe = Join-Path $InstallDir 'G560PowerWatch.new.exe'
    if (Test-Path $tmpExe) { Remove-Item -Force $tmpExe }
    Add-Type -TypeDefinition $CSharpSource `
        -OutputAssembly $tmpExe `
        -OutputType WindowsApplication `
        -ReferencedAssemblies @('System.dll', 'System.Core.dll', 'System.Drawing.dll', 'System.Windows.Forms.dll')
    Move-Item -Force $tmpExe $ExePath
    Set-Content -Path $HashPath -Value $sha -NoNewline
}

# Register per-user interactive logon Scheduled Task (no admin privileges required).
$action = New-ScheduledTaskAction -Execute $ExePath -Argument "--colour `"$ColourPath`""
$trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null

if (-not $InstallOnly) {
    Stop-G560Watcher
    Start-ScheduledTask -TaskName $TaskName
}

Write-Output "Installed $TaskName ($ExePath)"
