#define UNICODE
#define _UNICODE
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shellapi.h>
#include "render.h"

enum { TRAY=WM_APP+1, RELAYOUT, SECONDS=1, BOLD, RESET, QUIT, SMALL=10 };
static const WCHAR key[]=L"Software\\MiniClock";
static const GUID displayState={0x6fe69556,0x704a,0x47a0,{0x8f,0x24,0xc2,0x8d,0x93,0x6f,0xda,0x47}};
static HWND clockWindow;
static HPOWERNOTIFY power;
static NOTIFYICONDATAW tray;
static UINT taskbar;
static BOOL seconds, bold, anchored, sleeping, displayOff, dragging, menuOpen;
static int sizeIndex;
static POINT corner, dragOffset;
static HRESULT (WINAPI *monitorDpi)(HMONITOR,int,UINT*,UINT*);

static BOOL readValue(LPCWSTR name, DWORD *v) {
    DWORD len=sizeof(*v);
    return RegGetValueW(HKEY_CURRENT_USER,key,name,RRF_RT_REG_DWORD,NULL,v,&len)==ERROR_SUCCESS;
}

static void loadSettings(void) {
    DWORD v,x,y;
    seconds=readValue(L"ShowSeconds",&v) && v==1;
    bold=readValue(L"IsBold",&v) && v==1;
    sizeIndex=readValue(L"Size",&v) && v<=3?v:1;
    anchored=TRUE;
    if (readValue(L"AnchoredTopRight",&v) && !v &&
        readValue(L"CustomTopRightX",&x) && readValue(L"CustomTopRightY",&y)) {
        corner=(POINT){(LONG)x,(LONG)y};
        anchored=FALSE;
    }
}

static void writeValue(HKEY k,LPCWSTR name,DWORD v) {
    RegSetValueExW(k,name,0,REG_DWORD,(BYTE*)&v,sizeof v);
}

static void saveSettings(void) {
    HKEY k;
    if (RegCreateKeyExW(HKEY_CURRENT_USER,key,0,NULL,0,KEY_SET_VALUE,NULL,&k,NULL)) return;
    writeValue(k,L"ShowSeconds",seconds);
    writeValue(k,L"IsBold",bold);
    writeValue(k,L"Size",sizeIndex);
    if (anchored) {
        RegDeleteValueW(k,L"CustomTopRightX");
        RegDeleteValueW(k,L"CustomTopRightY");
    } else {
        writeValue(k,L"CustomTopRightX",corner.x);
        writeValue(k,L"CustomTopRightY",corner.y);
    }
    writeValue(k,L"AnchoredTopRight",anchored);
    RegCloseKey(k);
}

static void tick(void) {
    KillTimer(clockWindow,1);
    if (sleeping || displayOff || !cards) return;
    SYSTEMTIME now;
    GetLocalTime(&now);
    if (render(now,seconds)) {
        POINT origin={corner.x-frame.w+pad,corner.y-top}, zero={0};
        SIZE extent={frame.w,frame.h};
        BLENDFUNCTION blend={AC_SRC_OVER,0,255,AC_SRC_ALPHA};
        if (!UpdateLayeredWindow(clockWindow,NULL,&origin,&extent,frame.dc,&zero,0,&blend,ULW_ALPHA))
            PostMessageW(clockWindow,WM_CLOSE,0,0);
    }
    int delay=(seconds?1:60-min(now.wSecond,59))*1000+5-now.wMilliseconds;
    if (!SetTimer(clockWindow,1,delay,NULL)) PostMessageW(clockWindow,WM_CLOSE,0,0);
}

static void layout(BOOL force) {
    POINT probe=anchored?(POINT){0,0}:corner;
    if (dragging) GetCursorPos(&probe);
    else if (!anchored && probe.x>LONG_MIN) probe.x--; // exclusive right edge
    HMONITOR monitor=MonitorFromPoint(probe,MONITOR_DEFAULTTONEAREST);
    MONITORINFO info={.cbSize=sizeof info};
    if (!GetMonitorInfoW(monitor,&info)) return;
    RECT work=info.rcWork;
    UINT scale=96, vertical;
    if (!monitorDpi || FAILED(monitorDpi(monitor,0,&scale,&vertical))) {
        HDC screen=GetDC(NULL);
        scale=GetDeviceCaps(screen,LOGPIXELSX);
        ReleaseDC(NULL,screen);
    }
    if (scale<48 || scale>960) scale=96;
    BOOL resize=force || (int)scale!=dpi;
    if (resize && !rebuild(sizeIndex,scale,seconds,bold)) {
        cleanup();
        PostMessageW(clockWindow,WM_CLOSE,0,0);
        return;
    }
    if (anchored) corner=(POINT){work.right-px(16),work.top+px(12)};
    corner.x=min(work.right,max(work.left+frame.w-2*pad,corner.x));
    corner.y=max(work.top,min(work.bottom-tileH,corner.y));
    if (resize) tick();
    else SetWindowPos(clockWindow,HWND_TOPMOST,corner.x-frame.w+pad,corner.y-top,
                      0,0,SWP_NOACTIVATE|SWP_NOSIZE);
}

static void command(int id) {
    if (id==QUIT) { DestroyWindow(clockWindow); return; }
    if (id==SECONDS) seconds=!seconds;
    else if (id==BOLD) bold=!bold;
    else if (id==RESET) anchored=TRUE;
    else if (id>=SMALL && id<SMALL+4) sizeIndex=id-SMALL;
    else return;
    layout(TRUE);
    saveSettings();
}

static void popup(void) {
    if (menuOpen || dragging) return;
    POINT p;
    if (!GetCursorPos(&p)) return;
    HMENU menu=CreatePopupMenu(), sub=CreatePopupMenu();
    if (!menu || !sub) {
        if (menu) DestroyMenu(menu);
        if (sub) DestroyMenu(sub);
        return;
    }
    LPCWSTR labels[]={L"小",L"中",L"大",L"特大"};
    for (int i=0;i<4;i++) AppendMenuW(sub,MF_STRING,SMALL+i,labels[i]);
    CheckMenuRadioItem(sub,SMALL,SMALL+3,SMALL+sizeIndex,MF_BYCOMMAND);
    AppendMenuW(menu,seconds?MF_CHECKED:0,SECONDS,L"显示秒数");
    AppendMenuW(menu,bold?MF_CHECKED:0,BOLD,L"粗体数字");
    if (!AppendMenuW(menu,MF_POPUP,(UINT_PTR)sub,L"尺寸")) DestroyMenu(sub);
    AppendMenuW(menu,MF_SEPARATOR,0,NULL);
    AppendMenuW(menu,0,RESET,L"回到右上角");
    AppendMenuW(menu,MF_SEPARATOR,0,NULL);
    AppendMenuW(menu,0,QUIT,L"退出 MiniClock");
    menuOpen=TRUE;
    // TrackPopupMenu needs a foreground owner for outside-click dismissal,
    // especially when invoked from the notification area.
    SetForegroundWindow(clockWindow);
    int id=TrackPopupMenu(menu,TPM_RETURNCMD|TPM_RIGHTBUTTON|TPM_NONOTIFY,
                          p.x,p.y,0,clockWindow,NULL);
    menuOpen=FALSE;
    DestroyMenu(menu);
    PostMessageW(clockWindow,WM_NULL,0,0);
    command(id);
}

static LRESULT CALLBACK procedure(HWND h,UINT msg,WPARAM w,LPARAM l) {
    POINT p;
    if (taskbar && msg==taskbar) { Shell_NotifyIconW(NIM_ADD,&tray); return 0; }
    switch (msg) {
    case WM_MOUSEACTIVATE: return MA_NOACTIVATE;
    case WM_LBUTTONDOWN:
        if (!menuOpen && GetCursorPos(&p)) {
            dragOffset=(POINT){corner.x-p.x,corner.y-p.y};
            SetCapture(h);
            dragging=GetCapture()==h;
        }
        return 0;
    case WM_MOUSEMOVE:
        if (dragging && (w&MK_LBUTTON) && GetCursorPos(&p)) {
            corner=(POINT){p.x+dragOffset.x,p.y+dragOffset.y};
            anchored=FALSE;
            layout(FALSE);
        }
        return 0;
    case WM_LBUTTONUP:
        if (dragging) ReleaseCapture();
        return 0;
    case WM_CAPTURECHANGED:
        if (dragging && !anchored) saveSettings();
        dragging=FALSE;
        return 0;
    case TRAY:
        if (l==WM_RBUTTONUP) popup();
        return 0;
    case WM_RBUTTONUP: popup(); return 0;
    case WM_COMMAND: command(LOWORD(w)); return 0;
    case WM_TIMER:
    case WM_TIMECHANGE: tick(); return 0;
    case WM_DPICHANGED:
        // UpdateLayeredWindow can synchronously generate this message.
        PostMessageW(h,RELAYOUT,0,0);
        return 0;
    case RELAYOUT:
    case WM_DISPLAYCHANGE:
    case WM_SETTINGCHANGE:
        if (clockWindow) { layout(FALSE); tick(); }
        return 0;
    case WM_POWERBROADCAST:
        if (w==PBT_APMSUSPEND) sleeping=TRUE;
        else if (w==PBT_APMRESUMEAUTOMATIC || w==PBT_APMRESUMESUSPEND) sleeping=FALSE;
        else if (w==PBT_POWERSETTINGCHANGE && l) {
            POWERBROADCAST_SETTING *state=(void*)l;
            if (IsEqualGUID(&state->PowerSetting,&displayState) && state->DataLength==4)
                displayOff=state->Data[0]==0;
        }
        tick();
        return TRUE;
    case WM_DESTROY:
        KillTimer(h,1);
        Shell_NotifyIconW(NIM_DELETE,&tray);
        if (power) UnregisterPowerSettingNotification(power);
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(h,msg,w,l);
}

static int selfTest(void) {
    int result=0;
    for (int i=0;i<16;i++) for (int scale=96;scale<=192;scale+=24) {
        BOOL sec=i&4;
        SYSTEMTIME t={.wHour=23,.wMinute=59,.wSecond=58};
        if (!rebuild(i%4,scale,sec,i&8) || !render(t,sec) || render(t,sec)) {
            result=1;
            break;
        }
        t.wSecond++;
        if (!!render(t,sec)!=!!sec) result=2;
        for (int k=0;k<frame.w*frame.h;k++) {
            DWORD v=frame.pixels[k];
            if ((v&255)>(v>>24)) result=3;
        }
    }
    cleanup();
    return result;
}

int WINAPI WinMain(HINSTANCE app,HINSTANCE previous,LPSTR args,int show) {
    (void)previous;
    (void)show;
    (void)args;
    int count=0;
    LPWSTR *argv=CommandLineToArgvW(GetCommandLineW(),&count);
    BOOL test=argv && count==2 && !lstrcmpW(argv[1],L"--self-test");
    if (argv) LocalFree(argv);
    if (test) return selfTest();
    HANDLE mutex=CreateMutexW(NULL,FALSE,L"Local\\MiniClock");
    if (!mutex || GetLastError()==ERROR_ALREADY_EXISTS) return 0;
    // The manifest selects per-monitor v2 before any windows are created.
    HMODULE shcore=LoadLibraryExW(L"shcore.dll",NULL,LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (shcore) monitorDpi=(void*)GetProcAddress(shcore,"GetDpiForMonitor");
    loadSettings();
    HICON icon=LoadIconW(app,MAKEINTRESOURCEW(1));
    if (!icon) icon=LoadIconW(NULL,IDI_APPLICATION);
    WNDCLASSW wc={.lpfnWndProc=procedure,.hInstance=app,.hIcon=icon,
                  .hCursor=LoadCursorW(NULL,IDC_ARROW),.lpszClassName=L"MiniClock"};
    if (!RegisterClassW(&wc)) return 1;
    clockWindow=CreateWindowExW(WS_EX_LAYERED|WS_EX_NOACTIVATE|WS_EX_TOOLWINDOW|WS_EX_TOPMOST,
        wc.lpszClassName,L"MiniClock",WS_POPUP,0,0,1,1,NULL,NULL,app,NULL);
    if (!clockWindow) return 1;
    taskbar=RegisterWindowMessageW(L"TaskbarCreated");
    tray=(NOTIFYICONDATAW){.cbSize=sizeof tray,.hWnd=clockWindow,.uID=1,
        .uFlags=NIF_ICON|NIF_MESSAGE|NIF_TIP,.uCallbackMessage=TRAY,.hIcon=icon,.szTip=L"MiniClock"};
    Shell_NotifyIconW(NIM_ADD,&tray);
    power=RegisterPowerSettingNotification(clockWindow,&displayState,DEVICE_NOTIFY_WINDOW_HANDLE);
    layout(TRUE);
    ShowWindow(clockWindow,SW_SHOWNOACTIVATE);
    MSG msg;
    while (GetMessageW(&msg,NULL,0,0)>0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    cleanup();
    if (shcore) FreeLibrary(shcore);
    CloseHandle(mutex);
    return 0;
}
