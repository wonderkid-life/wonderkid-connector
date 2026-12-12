"""Manage the first fullscreen window and shutdown of the Football Life process we launch."""
import ctypes as C
from ctypes import wintypes as W
from contextlib import contextmanager
from pathlib import Path
import sys
import time


GAME_CLASS = "Smokepatch Football Life 2027"
GAME_EXE = "FL_2027.exe"
LAUNCHER = "FL 2027 start.exe"
WINDOW_START_TIMEOUT = 120
EXIT_GRACE_MS = 10000
BROWSERS = {"msedge.exe", "chrome.exe", "firefox.exe", "brave.exe", "vivaldi.exe", "opera.exe"}
SIGNALED, TIMEOUT, INFINITE = 0, 258, 0xFFFFFFFF
SYNCHRONIZE, QUERY_LIMITED, TERMINATE = 0x100000, 0x1000, 1
k = C.WinDLL("kernel32", use_last_error=True)
u = C.WinDLL("user32", use_last_error=True)
shell = C.WinDLL("shell32", use_last_error=True)
WINDOW_CALLBACK = C.WINFUNCTYPE(W.BOOL, W.HWND, W.LPARAM)


class ShellExecuteInfo(C.Structure):
    _fields_ = [
        ("size", W.DWORD), ("mask", W.ULONG), ("hwnd", W.HWND), ("verb", W.LPCWSTR),
        ("file", W.LPCWSTR), ("parameters", W.LPCWSTR), ("directory", W.LPCWSTR),
        ("show", C.c_int), ("instance", W.HANDLE), ("id_list", C.c_void_p),
        ("class_name", W.LPCWSTR), ("class_key", W.HANDLE), ("hot_key", W.DWORD),
        ("icon", W.HANDLE), ("process", W.HANDLE),
    ]


class ProcessEntry(C.Structure):
    _fields_ = [
        ("size", W.DWORD), ("usage", W.DWORD), ("pid", W.DWORD), ("heap", C.c_size_t),
        ("module", W.DWORD), ("threads", W.DWORD), ("parent", W.DWORD),
        ("priority", W.LONG), ("flags", W.DWORD), ("name", W.WCHAR * 260),
    ]


class MonitorInfo(C.Structure):
    _fields_ = [("size", W.DWORD), ("monitor", W.RECT), ("work", W.RECT), ("flags", W.DWORD)]


def signature(fn, result, *args):
    fn.restype, fn.argtypes = result, args


signature(shell.ShellExecuteExW, W.BOOL, C.POINTER(ShellExecuteInfo))
signature(k.GetProcessId, W.DWORD, W.HANDLE)
signature(k.GetProcessIdOfThread, W.DWORD, W.HANDLE)
signature(k.OpenProcess, W.HANDLE, W.DWORD, W.BOOL, W.DWORD)
signature(k.OpenThread, W.HANDLE, W.DWORD, W.BOOL, W.DWORD)
signature(k.CloseHandle, W.BOOL, W.HANDLE)
signature(k.CreateToolhelp32Snapshot, W.HANDLE, W.DWORD, W.DWORD)
signature(k.Process32FirstW, W.BOOL, W.HANDLE, C.POINTER(ProcessEntry))
signature(k.Process32NextW, W.BOOL, W.HANDLE, C.POINTER(ProcessEntry))
signature(k.QueryFullProcessImageNameW, W.BOOL, W.HANDLE, W.DWORD, W.LPWSTR, C.POINTER(W.DWORD))
signature(k.GetProcessTimes, W.BOOL, W.HANDLE, *([C.POINTER(W.FILETIME)] * 4))
signature(k.WaitForSingleObject, W.DWORD, W.HANDLE, W.DWORD)
signature(k.WaitForMultipleObjects, W.DWORD, W.DWORD, C.POINTER(W.HANDLE), W.BOOL, W.DWORD)
signature(k.TerminateProcess, W.BOOL, W.HANDLE, W.UINT)
signature(u.EnumWindows, W.BOOL, WINDOW_CALLBACK, W.LPARAM)
signature(u.GetWindowThreadProcessId, W.DWORD, W.HWND, C.POINTER(W.DWORD))
signature(u.GetClassNameW, C.c_int, W.HWND, W.LPWSTR, C.c_int)
signature(u.IsWindowVisible, W.BOOL, W.HWND)
signature(u.GetForegroundWindow, W.HWND)
signature(u.SetForegroundWindow, W.BOOL, W.HWND)
signature(u.IsIconic, W.BOOL, W.HWND)
signature(u.GetWindowLongW, W.LONG, W.HWND, C.c_int)
signature(u.GetWindowRect, W.BOOL, W.HWND, C.POINTER(W.RECT))
signature(u.MonitorFromWindow, W.HANDLE, W.HWND, W.DWORD)
signature(u.GetMonitorInfoW, W.BOOL, W.HANDLE, C.POINTER(MonitorInfo))
signature(u.SetThreadDpiAwarenessContext, W.HANDLE, W.HANDLE)


@contextmanager
def handle(value):
    if not value or value == C.c_void_p(-1).value:
        raise C.WinError(C.get_last_error())
    try:
        yield value
    finally:
        k.CloseHandle(value)


def launched_child(launcher_pid):
    with handle(k.CreateToolhelp32Snapshot(2, 0)) as snapshot:
        entry = ProcessEntry(size=C.sizeof(ProcessEntry))
        ok = k.Process32FirstW(snapshot, C.byref(entry))
        while ok:
            if entry.parent == launcher_pid and entry.name.casefold() == GAME_EXE.casefold():
                return entry.pid
            ok = k.Process32NextW(snapshot, C.byref(entry))
    return None


def creation_time(process):
    times = [W.FILETIME() for _ in range(4)]
    if not k.GetProcessTimes(process, *(C.byref(t) for t in times)):
        raise C.WinError(C.get_last_error())
    return (times[0].dwHighDateTime << 32) | times[0].dwLowDateTime


def image_path(process):
    name = C.create_unicode_buffer(32768)
    length = W.DWORD(len(name))
    if not k.QueryFullProcessImageNameW(process, 0, name, C.byref(length)):
        raise C.WinError(C.get_last_error())
    return Path(name.value)


def game_windows(pid):
    """Keep hidden game windows and visible dialogs, even while minimized."""
    found = []

    @WINDOW_CALLBACK
    def visit(hwnd, unused):
        owner = W.DWORD()
        tid = u.GetWindowThreadProcessId(hwnd, C.byref(owner))
        if owner.value == pid:
            name = C.create_unicode_buffer(256)
            u.GetClassNameW(hwnd, name, len(name))
            visible = bool(u.IsWindowVisible(hwnd))
            if visible or name.value == GAME_CLASS:
                found.append((hwnd, tid, name.value, visible))
        return True

    if not u.EnumWindows(visit, 0):
        raise C.WinError(C.get_last_error())
    return found


def window_owner(hwnd):
    pid = W.DWORD()
    u.GetWindowThreadProcessId(hwnd, C.byref(pid))
    return pid.value


def foreground_browser():
    hwnd = u.GetForegroundWindow()
    if hwnd:
        pid = window_owner(hwnd)
        try:
            with handle(k.OpenProcess(QUERY_LIMITED, False, pid)) as process:
                if image_path(process).name.casefold() in BROWSERS:
                    return hwnd, pid
        except OSError:
            pass
    return None


def focus_fullscreen_launch(hwnd, browser):
    if not browser or u.GetForegroundWindow() != browser[0] or u.IsIconic(hwnd):
        return
    style = u.GetWindowLongW(hwnd, -16)
    if style & (0x40000000 | 0x00c00000 | 0x00040000):  # WS_CHILD, WS_CAPTION or WS_THICKFRAME
        return
    bounds = W.RECT()
    display = MonitorInfo(size=C.sizeof(MonitorInfo))
    monitor = u.MonitorFromWindow(hwnd, 0)
    if not monitor or not u.GetMonitorInfoW(monitor, C.byref(display)) or not u.GetWindowRect(hwnd, C.byref(bounds)):
        return
    screen = display.monitor
    if (bounds.left <= screen.left and bounds.top <= screen.top and bounds.right >= screen.right
            and bounds.bottom >= screen.bottom and u.GetForegroundWindow() == browser[0]
            and window_owner(browser[0]) == browser[1]):
        # FL27 covers the monitor at startup but may leave input with the launching browser.
        # Ask Windows once. Subsequent task switches and replacement game windows belong to the player.
        if u.SetForegroundWindow(hwnd):
            print("Activated the Football Life fullscreen window on launch.", file=sys.stderr, flush=True)


def watch_game(game, pid, browser=None):
    while True:
        deadline = time.monotonic() + WINDOW_START_TIMEOUT
        while k.WaitForSingleObject(game, 250) == TIMEOUT:
            windows = game_windows(pid)
            primary = next((w for w in windows if w[2] == GAME_CLASS and w[3]), None)
            if primary:
                break
            if time.monotonic() >= deadline:
                return
        else:
            return

        hwnd, tid, _, _ = primary
        # A held thread handle cannot silently become a reused thread ID.
        with handle(k.OpenThread(SYNCHRONIZE | 0x0800, False, tid)) as gui:
            owner = W.DWORD()
            if (k.GetProcessIdOfThread(gui) != pid
                    or u.GetWindowThreadProcessId(hwnd, C.byref(owner)) != tid or owner.value != pid):
                return
            if browser:
                focus_fullscreen_launch(hwnd, browser)
                browser = None
            event = k.WaitForMultipleObjects(2, (W.HANDLE * 2)(game, gui), False, INFINITE)
            if event != SIGNALED + 1:
                return
            if k.WaitForSingleObject(game, EXIT_GRACE_MS) != TIMEOUT:
                return
            # A replacement window or a visible dialog can outlive the first
            # GUI thread during a display transition. Give it its own lifetime.
            if game_windows(pid):
                continue
            if not k.TerminateProcess(game, 0):
                if k.WaitForSingleObject(game, 0) != SIGNALED:
                    raise C.WinError(C.get_last_error())
            else:
                print(f"Football Life finished closing after its window thread exited (PID {pid}).",
                      file=sys.stderr, flush=True)
            return


def launch(directory):
    folder = Path(directory).resolve(strict=True)
    launcher_path = folder / LAUNCHER
    target = folder / GAME_EXE
    # Retain the official launcher's process object during discovery, including
    # the common case where the launcher exits before the first window appears.
    info = ShellExecuteInfo(size=C.sizeof(ShellExecuteInfo), mask=0x40 | 0x100,
                            verb="runas", file=str(launcher_path), directory=str(folder), show=1)
    u.SetThreadDpiAwarenessContext(C.c_void_p(-4))  # Per-monitor physical pixels on the helper thread.
    browser = foreground_browser()
    if not shell.ShellExecuteExW(C.byref(info)):
        raise C.WinError(C.get_last_error())
    with handle(info.process) as launcher:
        launcher_pid = k.GetProcessId(launcher)
        if not launcher_pid:
            raise C.WinError(C.get_last_error())
        print(launcher_pid, flush=True)
        deadline = time.monotonic() + WINDOW_START_TIMEOUT
        while time.monotonic() < deadline:
            pid = launched_child(launcher_pid)
            if pid:
                with handle(k.OpenProcess(SYNCHRONIZE | QUERY_LIMITED | TERMINATE, False, pid)) as game:
                    if (image_path(game) == target and creation_time(game) >= creation_time(launcher)
                            and launched_child(launcher_pid) == pid):
                        watch_game(game, pid, browser)
                return
            time.sleep(.25)


if __name__ == "__main__":
    launch(sys.argv[1])
