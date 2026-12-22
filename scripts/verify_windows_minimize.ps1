param([Parameter(Mandatory)][IntPtr]$Window)

$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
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
    private struct MonitorInfo
    {
        public uint Size;
        public Rect Monitor, Work;
        public uint Flags;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct GuiThreadInfo
    {
        public uint Size, Flags;
        public IntPtr Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        public Rect CaretRect;
    }

    private delegate bool EnumWindowsProc(IntPtr window, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr window, out Rect rect);

    [DllImport("user32.dll")]
    public static extern bool IsIconic(IntPtr window);

    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr window);

    [DllImport("user32.dll")]
    private static extern bool IsWindowEnabled(IntPtr window);

    [DllImport("user32.dll")]
    private static extern IntPtr GetWindow(IntPtr window, uint command);

    [DllImport("user32.dll")]
    private static extern bool PostMessage(IntPtr window, uint message, UIntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern IntPtr WindowFromPoint(Point point);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);

    [DllImport("user32.dll")]
    private static extern bool GetGUIThreadInfo(uint thread, ref GuiThreadInfo info);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
    private static extern int GetWindowLong(IntPtr window, int index);

    [DllImport("user32.dll", EntryPoint = "GetPropW", CharSet = CharSet.Unicode)]
    private static extern IntPtr GetProp(IntPtr window, string name);

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);

    [DllImport("user32.dll")]
    private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern IntPtr GetAncestor(IntPtr window, uint flags);

    public static bool Minimize(IntPtr window)
    {
        return PostMessage(window, 0x0112, new UIntPtr(0xF020), IntPtr.Zero);
    }

    public static bool Restore(IntPtr window)
    {
        return PostMessage(window, 0x0112, new UIntPtr(0xF120), IntPtr.Zero);
    }

    public static bool HasFirstFrame(IntPtr window)
    {
        return GetProp(window, "DTV_FIRST_FRAME") != IntPtr.Zero;
    }

    public static bool Pointer(IntPtr window, bool right, bool down)
    {
        IntPtr view = GetWindow(window, 5); // GW_CHILD: the embedded Flutter view.
        if (view == IntPtr.Zero) throw new InvalidOperationException("Flutter view is missing");
        uint message = right ? (down ? 0x0204u : 0x0205u) : (down ? 0x0201u : 0x0202u);
        return PostMessage(view, message, new UIntPtr(down ? (right ? 2u : 1u) : 0u),
                           new IntPtr((10 << 16) | 10));
    }

    public static void CheckMainWindow(IntPtr window)
    {
        if (!IsWindowVisible(window))
            throw new InvalidOperationException("DTV main window is not visible");
        if (!IsWindowEnabled(window))
            throw new InvalidOperationException("DTV main window is disabled");

        const long wsExTransparent = 0x00000020L;
        const long wsExLayered = 0x00080000L;
        long exStyle = (uint)GetWindowLong(window, -20);
        if ((exStyle & (wsExTransparent | wsExLayered)) != 0)
            throw new InvalidOperationException("DTV main window is transparent or click-through");

        uint process;
        GetWindowThreadProcessId(window, out process);
        var extraWindows = new List<IntPtr>();
        EnumWindows((candidate, lParam) =>
        {
            uint candidateProcess;
            GetWindowThreadProcessId(candidate, out candidateProcess);
            if (candidateProcess == process && candidate != window && IsWindowVisible(candidate))
            {
                Rect candidateRect;
                if (GetWindowRect(candidate, out candidateRect) &&
                    candidateRect.Right > candidateRect.Left &&
                    candidateRect.Bottom > candidateRect.Top)
                {
                    extraWindows.Add(candidate);
                }
            }
            return true;
        }, IntPtr.Zero);
        if (extraWindows.Count != 0)
            throw new InvalidOperationException("An extra visible DTV top-level window covers the desktop");

        IntPtr view = GetWindow(window, 5);
        Rect viewRect;
        if (view == IntPtr.Zero || !GetWindowRect(view, out viewRect) ||
            viewRect.Right <= viewRect.Left || viewRect.Bottom <= viewRect.Top)
            throw new InvalidOperationException("Flutter view is missing or has no visible area");
    }

    public static Rect CheckDesktopExposed(IntPtr window)
    {
        Rect bounds;
        if (!GetWindowRect(window, out bounds))
            throw new InvalidOperationException("Could not read DTV window bounds");

        IntPtr monitor = MonitorFromWindow(window, 2); // MONITOR_DEFAULTTONEAREST
        var info = new MonitorInfo { Size = (uint)Marshal.SizeOf(typeof(MonitorInfo)) };
        if (monitor != IntPtr.Zero && GetMonitorInfo(monitor, ref info))
        {
            if (bounds.Left < info.Work.Left || bounds.Top < info.Work.Top ||
                bounds.Right > info.Work.Right || bounds.Bottom > info.Work.Bottom)
                throw new InvalidOperationException("DTV window extends beyond the monitor work area");

            int rightStrip = info.Work.Right - bounds.Right;
            if (rightStrip >= 40)
            {
                var probe = new Point
                {
                    X = bounds.Right + rightStrip / 2,
                    Y = bounds.Top + (bounds.Bottom - bounds.Top) / 2
                };
                uint process;
                GetWindowThreadProcessId(window, out process);
                IntPtr target = WindowFromPoint(probe);
                IntPtr root = target == IntPtr.Zero ? IntPtr.Zero : GetAncestor(target, 2);
                uint targetProcess;
                if (root != IntPtr.Zero &&
                    GetWindowThreadProcessId(root, out targetProcess) != 0 &&
                    targetProcess == process)
                {
                    throw new InvalidOperationException("DTV covers the desktop to the right of its window");
                }
            }
        }
        return bounds;
    }

    public static void CheckCapture(IntPtr window)
    {
        uint process;
        uint thread = GetWindowThreadProcessId(window, out process);
        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        if (thread == 0 || !GetGUIThreadInfo(thread, ref info))
            throw new InvalidOperationException("DTV window thread could not be inspected");
        if (info.Capture != IntPtr.Zero)
            throw new InvalidOperationException("DTV retained mouse capture without a held button");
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

        int width = previousBounds.Right - previousBounds.Left;
        int height = previousBounds.Bottom - previousBounds.Top;
        for (int row = 0; row < 4; row++)
        {
            for (int column = 0; column < 4; column++)
            {
                var probe = new Point
                {
                    X = previousBounds.Left + width * (column * 2 + 1) / 8,
                    Y = previousBounds.Top + height * (row * 2 + 1) / 8
                };
                IntPtr target = WindowFromPoint(probe);
                IntPtr root = target == IntPtr.Zero ? IntPtr.Zero : GetAncestor(target, 2);
                uint targetProcess;
                if (root != IntPtr.Zero &&
                    GetWindowThreadProcessId(root, out targetProcess) != 0 &&
                    targetProcess == process)
                {
                    throw new InvalidOperationException(
                        "A DTV window still covers the desktop after minimize");
                }
            }
        }
    }
}
'@

if ($Window -eq [IntPtr]::Zero) {
    throw 'DTV window handle is missing'
}
for ($attempt = 0; $attempt -lt 30 -and ![DtvWindowCheck]::HasFirstFrame($Window); $attempt++) {
    Start-Sleep -Milliseconds 100
}
if (![DtvWindowCheck]::HasFirstFrame($Window)) {
    throw 'DTV did not render its first Flutter frame'
}
[DtvWindowCheck]::CheckMainWindow($Window)
$bounds = [DtvWindowCheck]::CheckDesktopExposed($Window)
[DtvWindowCheck]::CheckCapture($Window)
foreach ($rightButton in @($false, $true)) {
    # Exercise only the new DTV process's view; no desktop input injection.
    if (![DtvWindowCheck]::Pointer($Window, $rightButton, $true)) { throw 'Could not post pointer press' }
    try {
        Start-Sleep -Milliseconds 300
        [DtvWindowCheck]::CheckCapture($Window)
    } finally {
        [DtvWindowCheck]::Pointer($Window, $rightButton, $false) | Out-Null
    }
}
if (![DtvWindowCheck]::Minimize($Window)) { throw 'Could not request DTV minimize' }
for ($attempt = 0; $attempt -lt 30 -and ![DtvWindowCheck]::IsIconic($Window); $attempt++) {
    Start-Sleep -Milliseconds 100
}
if (![DtvWindowCheck]::IsIconic($Window)) { throw 'DTV did not minimize' }
[DtvWindowCheck]::CheckInput($Window, $bounds)
if (![DtvWindowCheck]::Restore($Window)) { throw 'Could not request DTV restore' }
for ($attempt = 0; $attempt -lt 30 -and [DtvWindowCheck]::IsIconic($Window); $attempt++) {
    Start-Sleep -Milliseconds 100
}
if ([DtvWindowCheck]::IsIconic($Window)) { throw 'DTV did not restore' }
Start-Sleep -Milliseconds 200
[DtvWindowCheck]::CheckCapture($Window)
[DtvWindowCheck]::CheckMainWindow($Window)
[DtvWindowCheck]::CheckDesktopExposed($Window) | Out-Null
Write-Output 'DTV first frame, desktop hit area, left/right input, minimize and restore checks passed.'
