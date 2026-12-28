# Build and install HuePowerWatch.exe on Windows to sync Philips Hue Play light
# bars with Windows boot/logon, sleep/wake (S3 & Modern Standby), and shutdown.
#
# Reads %LOCALAPPDATA%\hue-lighting\state.json (written from WSL by
# `hue power sync-windows` on set-theme and chezmoi apply) and talks directly to
# the Hue Bridge over local HTTPS with no WSL dependency at sleep/shutdown time.
#
# Compiles a tiny Win32 GUI-subsystem .exe using built-in .NET 4 (no console
# flash, no elevation required) and registers a per-user Scheduled Task
# ("HueLightingPower") at logon.
#
# Usage:
#   hue-power-windows.ps1 [-StatePath <path>] [-InstallOnly] [-Uninstall]
param(
    [string]$StatePath = (Join-Path $env:LOCALAPPDATA 'hue-lighting\state.json'),
    [switch]$InstallOnly,
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'

$InstallDir = Split-Path -Parent $StatePath
$ExePath = Join-Path $InstallDir 'HuePowerWatch.exe'
$HashPath = Join-Path $InstallDir 'HuePowerWatch.sha256'
$TaskName = 'HueLightingPower'

function Stop-HueWatcher {
    try {
        $ev = [System.Threading.EventWaitHandle]::OpenExisting('Local\HueLightingPowerStop')
        [void]$ev.Set()
        $ev.Dispose()
        Start-Sleep -Milliseconds 300
    } catch { }
    Get-Process -Name 'HuePowerWatch' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}

if ($Uninstall) {
    Stop-HueWatcher
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    if (Test-Path $ExePath) { Remove-Item -Force $ExePath }
    if (Test-Path $HashPath) { Remove-Item -Force $HashPath }
    Write-Output "Uninstalled $TaskName"
    exit 0
}

$CSharpSource = @'
using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Security;
using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace HuePowerWatch {
    sealed class HueLight {
        public string Id;
        public string Name;
        public bool HasXy;
        public double X;
        public double Y;
    }

    sealed class HueState {
        public string BridgeIp;
        public string AppKey;
        public string Mode;
        public bool HasXy;
        public double X;
        public double Y;
        public double Brightness;
        public List<HueLight> Lights = new List<HueLight>();
    }

    static class HueApi {
        static readonly JavaScriptSerializer Json = new JavaScriptSerializer();

        static HueApi() {
            try {
                ServicePointManager.SecurityProtocol = (SecurityProtocolType)3072 | (SecurityProtocolType)12288;
            } catch {
                ServicePointManager.SecurityProtocol = (SecurityProtocolType)3072;
            }
            ServicePointManager.Expect100Continue = false;
            ServicePointManager.DefaultConnectionLimit = 16;
        }

        public static HueState LoadState(string path) {
            if (!File.Exists(path)) return null;
            var raw = File.ReadAllText(path, Encoding.UTF8);
            var dict = Json.DeserializeObject(raw) as Dictionary<string, object>;
            if (dict == null) return null;

            var st = new HueState {
                BridgeIp = GetString(dict, "bridge_ip"),
                AppKey = GetString(dict, "app_key"),
                Mode = GetString(dict, "mode") ?? "dark",
                Brightness = GetDouble(dict, "brightness", 25.0),
            };
            if (string.IsNullOrEmpty(st.BridgeIp) || string.IsNullOrEmpty(st.AppKey)) return null;

            var xy = dict.ContainsKey("xy") ? dict["xy"] as Dictionary<string, object> : null;
            if (xy != null && xy.ContainsKey("x") && xy.ContainsKey("y")) {
                st.HasXy = true;
                st.X = Convert.ToDouble(xy["x"], CultureInfo.InvariantCulture);
                st.Y = Convert.ToDouble(xy["y"], CultureInfo.InvariantCulture);
            }

            if (dict.ContainsKey("lights")) {
                var arr = dict["lights"] as object[];
                if (arr != null) {
                    foreach (var item in arr) {
                        var ld = item as Dictionary<string, object>;
                        if (ld == null) continue;
                        var id = GetString(ld, "id");
                        if (string.IsNullOrEmpty(id)) continue;
                        var hl = new HueLight { Id = id, Name = GetString(ld, "name") ?? id };
                        var lxy = ld.ContainsKey("xy") ? ld["xy"] as Dictionary<string, object> : null;
                        if (lxy != null && lxy.ContainsKey("x") && lxy.ContainsKey("y")) {
                            hl.HasXy = true;
                            hl.X = Convert.ToDouble(lxy["x"], CultureInfo.InvariantCulture);
                            hl.Y = Convert.ToDouble(lxy["y"], CultureInfo.InvariantCulture);
                        }
                        st.Lights.Add(hl);
                    }
                }
            }
            return st;
        }

        static string GetString(Dictionary<string, object> d, string k) {
            object v;
            return (d.TryGetValue(k, out v) && v != null) ? v.ToString() : null;
        }

        static double GetDouble(Dictionary<string, object> d, string k, double fallback) {
            object v;
            if (d.TryGetValue(k, out v) && v != null) {
                try { return Convert.ToDouble(v, CultureInfo.InvariantCulture); } catch { }
            }
            return fallback;
        }

        public static string FormatError(Exception ex) {
            var agg = ex as AggregateException;
            if (agg != null) {
                var flat = agg.Flatten();
                if (flat.InnerExceptions.Count > 0) ex = flat.InnerExceptions[0];
            }
            var cur = ex;
            while (cur.InnerException != null) cur = cur.InnerException;
            return cur.GetType().Name + ": " + cur.Message;
        }

        static string Request(string bridgeIp, string appKey, string method, string path, string body, int timeoutMs) {
            var req = (HttpWebRequest)WebRequest.Create("https://" + bridgeIp + path);
            req.Method = method;
            req.Timeout = timeoutMs;
            req.ReadWriteTimeout = timeoutMs;
            req.KeepAlive = false;
            // Hue Bridges use a self-signed cert whose CN is the bridge ID rather than its LAN IP.
            req.ServerCertificateValidationCallback = delegate { return true; };
            req.Headers.Add("hue-application-key", appKey);
            req.Accept = "application/json";
            if (body != null) {
                var bytes = Encoding.UTF8.GetBytes(body);
                req.ContentType = "application/json";
                req.ContentLength = bytes.Length;
                using (var s = req.GetRequestStream()) s.Write(bytes, 0, bytes.Length);
            }
            using (var resp = (HttpWebResponse)req.GetResponse())
            using (var sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8)) {
                return sr.ReadToEnd();
            }
        }

        static List<HueLight> DiscoverPlayBars(HueState st, int timeoutMs) {
            var list = new List<HueLight>();
            var raw = Request(st.BridgeIp, st.AppKey, "GET", "/clip/v2/resource/light", null, timeoutMs);
            var root = Json.DeserializeObject(raw) as Dictionary<string, object>;
            if (root == null || !root.ContainsKey("data")) return list;
            var data = root["data"] as object[];
            if (data == null) return list;
            foreach (var item in data) {
                var ld = item as Dictionary<string, object>;
                if (ld == null) continue;
                var meta = ld.ContainsKey("metadata") ? ld["metadata"] as Dictionary<string, object> : null;
                var arch = meta != null ? (GetString(meta, "archetype") ?? "").ToLowerInvariant() : "";
                var name = meta != null ? (GetString(meta, "name") ?? "") : "";
                bool isBar = arch == "hue_play" || (arch == "" && (name.ToLowerInvariant().Contains("hue play") || name.ToLowerInvariant().Contains("light bar")));
                if (!isBar) continue;
                var id = GetString(ld, "id");
                if (!string.IsNullOrEmpty(id)) list.Add(new HueLight { Id = id, Name = name });
            }
            return list;
        }

        public static bool Apply(HueState st, bool turnOff, int timeoutMs, Action<string> log) {
            if (st == null) return false;
            var targets = st.Lights;
            if (targets.Count == 0) {
                targets = DiscoverPlayBars(st, timeoutMs);
                if (targets.Count == 0) {
                    log("no Hue Play light bars found");
                    return false;
                }
            }
            bool wantOff = turnOff || string.Equals(st.Mode, "light", StringComparison.OrdinalIgnoreCase);
            var tasks = new List<Task<bool>>();
            foreach (var lt in targets) {
                var light = lt;
                tasks.Add(Task.Run(() => {
                    var payload = new Dictionary<string, object>();
                    if (wantOff) {
                        payload["on"] = new Dictionary<string, object> { { "on", false } };
                        payload["dynamics"] = new Dictionary<string, object> { { "duration", 200 } };
                    } else {
                        payload["on"] = new Dictionary<string, object> { { "on", true } };
                        double x = light.HasXy ? light.X : st.X;
                        double y = light.HasXy ? light.Y : st.Y;
                        if (light.HasXy || st.HasXy) {
                            payload["color"] = new Dictionary<string, object> {
                                { "xy", new Dictionary<string, object> { { "x", Math.Round(x, 4) }, { "y", Math.Round(y, 4) } } }
                            };
                        }
                        payload["dimming"] = new Dictionary<string, object> { { "brightness", Math.Round(st.Brightness, 2) } };
                        payload["dynamics"] = new Dictionary<string, object> { { "duration", 400 } };
                    }
                    Request(st.BridgeIp, st.AppKey, "PUT", "/clip/v2/resource/light/" + light.Id, Json.Serialize(payload), timeoutMs);
                    return true;
                }));
            }
            if (!Task.WaitAll(tasks.ToArray(), timeoutMs + 500)) {
                throw new TimeoutException("Hue Bridge request timed out");
            }
            return true;
        }
    }

    sealed class PowerWindow : NativeWindow, IDisposable {
        const int WM_QUERYENDSESSION = 0x0011;
        const int WM_ENDSESSION = 0x0016;
        const int WM_POWERBROADCAST = 0x0218;
        const int PBT_APMSUSPEND = 0x0004;
        const int PBT_APMRESUMESUSPEND = 0x0007;
        const int PBT_APMRESUMEAUTOMATIC = 0x0012;
        const int DEVICE_NOTIFY_WINDOW_HANDLE = 0x00000000;

        [DllImport("user32.dll", SetLastError = true)]
        static extern IntPtr RegisterSuspendResumeNotification(IntPtr hRecipient, int flags);

        [DllImport("user32.dll", SetLastError = true)]
        static extern bool UnregisterSuspendResumeNotification(IntPtr handle);

        readonly string statePath;
        readonly Action<string> log;
        IntPtr suspendReg = IntPtr.Zero;
        DateTime lastOff = DateTime.MinValue;
        DateTime lastResume = DateTime.MinValue;

        public PowerWindow(string statePath, Action<string> log) {
            this.statePath = statePath;
            this.log = log;
            var cp = new CreateParams { Caption = "HueLightingPowerWatcher" };
            CreateHandle(cp);
            try {
                suspendReg = RegisterSuspendResumeNotification(Handle, DEVICE_NOTIFY_WINDOW_HANDLE);
            } catch (Exception ex) {
                log("RegisterSuspendResumeNotification skipped: " + ex.Message);
            }
        }

        void HandleOff(string reason) {
            var now = DateTime.UtcNow;
            if ((now - lastOff).TotalSeconds < 5.0) return;
            lastOff = now;
            try {
                var st = HueApi.LoadState(statePath);
                if (st != null) {
                    HueApi.Apply(st, true, 1500, log);
                    log(reason + ": lights -> off");
                }
            } catch (Exception ex) {
                log(reason + ": off failed (" + HueApi.FormatError(ex) + ")");
            }
        }

        public void HandleRestoreAsync(string reason, int waitNetworkSec) {
            var now = DateTime.UtcNow;
            if ((now - lastResume).TotalSeconds < 4.0) return;
            lastResume = now;
            ThreadPool.QueueUserWorkItem(_ => {
                var deadline = DateTime.UtcNow.AddSeconds(waitNetworkSec);
                while (true) {
                    try {
                        var st = HueApi.LoadState(statePath);
                        if (st == null) return;
                        HueApi.Apply(st, false, 2500, log);
                        log(reason + ": lights -> " + (st.Mode == "light" ? "off (light theme)" : "on (dark theme)"));
                        return;
                    } catch (Exception ex) {
                        if (DateTime.UtcNow >= deadline) {
                            log(reason + ": restore gave up (" + HueApi.FormatError(ex) + ")");
                            return;
                        }
                        Thread.Sleep(1500);
                    }
                }
            });
        }

        protected override void WndProc(ref Message m) {
            if (m.Msg == WM_POWERBROADCAST) {
                int ev = m.WParam.ToInt32();
                if (ev == PBT_APMSUSPEND) {
                    HandleOff("suspend");
                } else if (ev == PBT_APMRESUMEAUTOMATIC || ev == PBT_APMRESUMESUSPEND) {
                    HandleRestoreAsync("resume", 15);
                }
            } else if (m.Msg == WM_QUERYENDSESSION) {
                HandleOff("shutdown");
                m.Result = (IntPtr)1;
                return;
            } else if (m.Msg == WM_ENDSESSION) {
                if (m.WParam != IntPtr.Zero) HandleOff("endsession");
            }
            base.WndProc(ref m);
        }

        public void Dispose() {
            if (suspendReg != IntPtr.Zero) {
                UnregisterSuspendResumeNotification(suspendReg);
                suspendReg = IntPtr.Zero;
            }
            if (Handle != IntPtr.Zero) DestroyHandle();
        }
    }

    public static class Program {
        static string LogPath;
        static readonly object LogLock = new object();

        static void Log(string message) {
            if (string.IsNullOrEmpty(LogPath)) return;
            lock (LogLock) {
                try {
                    File.AppendAllText(LogPath, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss ") + message + Environment.NewLine, Encoding.UTF8);
                } catch { }
            }
        }

        static void TrimLog() {
            try {
                if (!File.Exists(LogPath)) return;
                var lines = File.ReadAllLines(LogPath);
                if (lines.Length > 200) {
                    var keep = new string[200];
                    Array.Copy(lines, lines.Length - 200, keep, 0, 200);
                    File.WriteAllLines(LogPath, keep, Encoding.UTF8);
                }
            } catch { }
        }

        [STAThread]
        public static int Main(string[] args) {
            string statePath = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "hue-lighting",
                "state.json"
            );
            string once = null;
            bool replace = false;
            bool noRestore = false;

            for (int i = 0; i < args.Length; i++) {
                if (args[i] == "--state" && i + 1 < args.Length) { statePath = args[++i]; }
                else if (args[i] == "--once" && i + 1 < args.Length) { once = args[++i].ToLowerInvariant(); }
                else if (args[i] == "--replace") { replace = true; }
                else if (args[i] == "--no-restore") { noRestore = true; }
            }

            LogPath = Path.Combine(Path.GetDirectoryName(statePath) ?? ".", "watcher.log");
            TrimLog();

            if (once != null) {
                try {
                    var st = HueApi.LoadState(statePath);
                    if (st == null) return 3;
                    HueApi.Apply(st, once == "off", 2500, Log);
                    Log("once " + once + ": ok");
                    return 0;
                } catch (Exception ex) {
                    Log("once " + once + ": failed (" + HueApi.FormatError(ex) + ")");
                    return 3;
                }
            }

            var stopEvent = new EventWaitHandle(false, EventResetMode.ManualReset, "Local\\HueLightingPowerStop");
            bool createdNew;
            using (var mutex = new Mutex(true, "Local\\HueLightingPowerMutex", out createdNew)) {
                if (!createdNew) {
                    if (!replace) return 0;
                    stopEvent.Set();
                    try {
                        if (!mutex.WaitOne(3000)) return 0;
                    } catch (AbandonedMutexException) { }
                }
                stopEvent.Reset();

                Log("watcher started");
                using (var win = new PowerWindow(statePath, Log)) {
                    if (!noRestore) win.HandleRestoreAsync("startup", 15);
                    var stopper = new Thread(() => {
                        stopEvent.WaitOne();
                        Log("watcher stopping (replaced)");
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

# Lock down state.json (contains Hue Bridge app_key) to current user only.
if (Test-Path $StatePath) {
    & icacls.exe $StatePath /inheritance:r /grant:r "$($env:USERNAME):(R,W)" | Out-Null
}

# Recompile only when source changed or binary is missing.
$sha = [System.BitConverter]::ToString(
    [System.Security.Cryptography.SHA256]::Create().ComputeHash([System.Text.Encoding]::UTF8.GetBytes($CSharpSource))
).Replace('-', '').ToLowerInvariant()
$existingSha = if (Test-Path $HashPath) { (Get-Content -Raw $HashPath).Trim() } else { '' }

if (-not (Test-Path $ExePath) -or $existingSha -ne $sha) {
    Stop-HueWatcher
    $tmpExe = Join-Path $InstallDir 'HuePowerWatch.new.exe'
    if (Test-Path $tmpExe) { Remove-Item -Force $tmpExe }
    Add-Type -TypeDefinition $CSharpSource `
        -OutputAssembly $tmpExe `
        -OutputType WindowsApplication `
        -ReferencedAssemblies @('System.dll', 'System.Core.dll', 'System.Windows.Forms.dll', 'System.Web.Extensions.dll')
    Move-Item -Force $tmpExe $ExePath
    Set-Content -Path $HashPath -Value $sha -NoNewline
}

# Register per-user logon Scheduled Task (no admin privileges required).
$action = New-ScheduledTaskAction -Execute $ExePath -Argument "--state `"$StatePath`""
$trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null

if (-not $InstallOnly) {
    Start-Process -FilePath $ExePath -ArgumentList @('--state', $StatePath, '--replace', '--no-restore') -WindowStyle Hidden
}

Write-Output "Installed $TaskName ($ExePath)"
