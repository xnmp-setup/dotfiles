# Windows counterpart of ~/.local/bin/g560-lighting: sets every lighting zone
# of a Logitech G560 to one static colour via HID++ 2.0 feature 0x8070
# (ColorLEDEffects). set-theme runs it from WSL, which cannot see the HID
# device (windows_theme_g560 in windows-theme.sh). Needs no elevation, driver
# or G HUB; runs in Windows PowerShell 5.1.
#
# If G HUB is running, or Windows Dynamic Lighting is switched on for the
# G560, they may repaint the speaker afterwards.
#
# Usage: g560-lighting.ps1 RRGGBB
# Exit status as g560-lighting: 0 applied, 3 no G560 connected, 75 present but
# not ready, 1 anything else. The last output line says why.
param([string]$Colour)

$ErrorActionPreference = 'Stop'
$ExitNotConnected = 3
$ExitTempFail = 75
$FeatureLed = [byte[]](0x80, 0x70)
$EffectFixed = 1

if ($Colour -notmatch '^#?([0-9a-fA-F]{6})$') { "bad colour '$Colour', want RRGGBB"; exit 1 }
$hex = $Matches[1].ToLower()
$rgb = [byte[]](0, 2, 4 | ForEach-Object { [Convert]::ToByte($hex.Substring($_, 2), 16) })

try {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

public sealed class HidppDevice : IDisposable {
    const int ReportLength = 20;      // HID++ long report, ID 0x11
    const byte DeviceIndex = 0xFF;    // direct-attached (non-receiver) device
    const byte SoftwareId = 0x0A;     // marks replies to us among other clients'

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern SafeFileHandle CreateFile(string name, uint access, uint share,
        IntPtr security, uint disposition, uint flags, IntPtr template);
    [DllImport("hid.dll")]
    static extern bool HidD_GetPreparsedData(SafeFileHandle device, out IntPtr data);
    [DllImport("hid.dll")]
    static extern bool HidD_FreePreparsedData(IntPtr data);
    [DllImport("hid.dll")]
    static extern int HidP_GetCaps(IntPtr data, [Out] byte[] caps);

    static SafeFileHandle Open(string path, uint access) {
        // share read+write, OPEN_EXISTING, FILE_FLAG_OVERLAPPED
        return CreateFile(path, access, 3, IntPtr.Zero, 3, 0x40000000, IntPtr.Zero);
    }

    // The G560 exposes several collections; HID++ is the vendor-defined one
    // (usage page 0xFFxx) taking 20-byte reports both ways.
    public static bool IsHidpp(string path) {
        using (var handle = Open(path, 0)) {
            IntPtr data;
            if (handle.IsInvalid || !HidD_GetPreparsedData(handle, out data)) return false;
            try {
                var caps = new byte[64];  // HIDP_CAPS
                HidP_GetCaps(data, caps);
                return caps[3] == 0xFF
                    && BitConverter.ToUInt16(caps, 4) == ReportLength
                    && BitConverter.ToUInt16(caps, 6) == ReportLength;
            } finally { HidD_FreePreparsedData(data); }
        }
    }

    readonly FileStream stream;

    public HidppDevice(string path) {
        var handle = Open(path, 0xC0000000);  // GENERIC_READ | GENERIC_WRITE
        if (handle.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
        stream = new FileStream(handle, FileAccess.ReadWrite, 64, true);
    }

    // Returns the reply's parameter bytes.
    public byte[] Request(byte feature, int function, byte[] parameters) {
        var message = new byte[ReportLength];
        message[0] = 0x11;
        message[1] = DeviceIndex;
        message[2] = feature;
        message[3] = (byte)((function << 4) | SoftwareId);
        parameters.CopyTo(message, 4);
        var deadline = DateTime.UtcNow.AddSeconds(1);
        if (!stream.WriteAsync(message, 0, message.Length).Wait(1000))
            throw new TimeoutException("write timed out");
        while (true) {
            var reply = new byte[64];
            var read = stream.ReadAsync(reply, 0, reply.Length);
            var left = (int)Math.Max(0, (deadline - DateTime.UtcNow).TotalMilliseconds);
            if (!read.Wait(left))
                throw new TimeoutException(String.Format("no reply to feature {0:x2} function {1}", feature, function));
            if (reply[0] != 0x11 || reply[1] != DeviceIndex) continue;
            if (reply[2] == 0xFF && reply[3] == feature && reply[4] == message[3])
                throw new InvalidOperationException(String.Format(
                    "HID++ error {0:x2} on feature {1:x2} function {2}", reply[5], feature, function));
            if (reply[2] == feature && reply[3] == message[3]) {
                var result = new byte[ReportLength - 4];
                Array.Copy(reply, 4, result, 0, result.Length);
                return result;
            }
        }
    }

    public void Dispose() { stream.Dispose(); }
}
'@

    $hidInterface = '{4d1e55b2-f16f-11cf-88cb-001111000030}'
    $collections = @(Get-PnpDevice -PresentOnly -Class HIDClass -ErrorAction SilentlyContinue |
        Where-Object InstanceId -like 'HID\VID_046D&PID_0A78&*' |
        ForEach-Object { '\\?\' + $_.InstanceId.Replace('\', '#') + '#' + $hidInterface })
    if (-not $collections) { 'G560 not connected'; exit $ExitNotConnected }
    $path = $collections | Where-Object { [HidppDevice]::IsHidpp($_) } | Select-Object -First 1
    if (-not $path) { 'G560 HID++ interface not ready'; exit $ExitTempFail }

    $device = New-Object HidppDevice $path
    try {
        $led = $device.Request(0, 0, $FeatureLed)[0]                   # root.getFeature
        if ($led -eq 0) { 'device does not expose feature 0x8070'; exit 1 }
        $zones = $device.Request($led, 0, [byte[]]@())[0]              # getInfo
        $applied = 0
        for ($zone = 0; $zone -lt $zones; $zone++) {
            $effects = $device.Request($led, 1, [byte[]]@($zone))[3]   # getZoneInfo
            for ($effect = 0; $effect -lt $effects; $effect++) {
                $info = $device.Request($led, 2, [byte[]]($zone, $effect))  # getZoneEffectInfo
                if (($info[2] * 256 + $info[3]) -ne $EffectFixed) { continue }
                [void]$device.Request($led, 3, [byte[]](@($zone, $effect) + $rgb))  # setZoneEffect
                "zone ${zone}: fixed #$hex"
                $applied++
                break
            }
        }
        if (-not $applied) { 'no lighting zone supports a fixed colour'; exit 1 }
    } finally { $device.Dispose() }
    exit 0
} catch {
    $cause = $_.Exception.GetBaseException()
    ($cause.Message -replace '\s+', ' ')
    if ($cause -is [TimeoutException]) { exit $ExitTempFail }
    exit 1
}
