param([Parameter(Mandatory)][IntPtr]$Window)

$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class DtvWindowCheck
{
    [StructLayout(LayoutKind.Sequential)]
    public struct Rect
    {
        public int Left, Top, Right, Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Point
    {
        public int X, Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct GuiThreadInfo
    {
        public uint Size, Flags;
        public IntPtr Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        public Rect CaretRect;
    }

    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr window, out Rect rect);

    [DllImport("user32.dll")]
    public static extern bool IsIconic(IntPtr window);

    [DllImport("user32.dll")]
    private static extern bool PostMessage(IntPtr window, uint message, UIntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern IntPtr WindowFromPoint(Point point);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);

    [DllImport("user32.dll")]
    private static extern bool GetGUIThreadInfo(uint thread, ref GuiThreadInfo info);

    public static bool Minimize(IntPtr window)
    {
        return PostMessage(window, 0x0112, new UIntPtr(0xF020), IntPtr.Zero);
    }

    public static void CheckInput(IntPtr window, Rect previousBounds)
    {
        uint process;
        uint thread = GetWindowThreadProcessId(window, out process);
        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        if (thread == 0 || !GetGUIThreadInfo(thread, ref info))
            throw new InvalidOperationException("DTV window thread could not be inspected");
        if (info.Capture != IntPtr.Zero)
            throw new InvalidOperationException("DTV window thread retained mouse capture");

        var center = new Point {
            X = previousBounds.Left + (previousBounds.Right - previousBounds.Left) / 2,
            Y = previousBounds.Top + (previousBounds.Bottom - previousBounds.Top) / 2
        };
        IntPtr target = WindowFromPoint(center);
        uint targetProcess;
        if (target != IntPtr.Zero &&
            GetWindowThreadProcessId(target, out targetProcess) != 0 &&
            targetProcess == process)
            throw new InvalidOperationException("A DTV window still covers the desktop after minimize");
    }
}
'@

$bounds = [DtvWindowCheck+Rect]::new()
if ($Window -eq [IntPtr]::Zero -or ![DtvWindowCheck]::GetWindowRect($Window, [ref]$bounds)) {
    throw 'Could not read the DTV window before minimize'
}
if (![DtvWindowCheck]::Minimize($Window)) { throw 'Could not request DTV minimize' }
for ($attempt = 0; $attempt -lt 30 -and ![DtvWindowCheck]::IsIconic($Window); $attempt++) {
    Start-Sleep -Milliseconds 100
}
if (![DtvWindowCheck]::IsIconic($Window)) { throw 'DTV did not minimize' }
[DtvWindowCheck]::CheckInput($Window, $bounds)
Write-Output 'DTV minimized and released desktop input.'
