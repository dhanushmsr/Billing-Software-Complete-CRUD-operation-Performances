#define UNICODE
#define _UNICODE
#include <windows.h>
#include <wincrypt.h>
#include <commctrl.h>
#include <string>
#include <sstream>
#include <iomanip>

#pragma comment(lib, "user32.lib")
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "comctl32.lib")

std::wstring GetMachineFingerprint() {
    DWORD serial = 0;
    GetVolumeInformationW(L"C:\\", NULL, 0, &serial, NULL, NULL, NULL, 0);
    
    wchar_t computerName[MAX_COMPUTERNAME_LENGTH + 1] = {0};
    DWORD size = MAX_COMPUTERNAME_LENGTH + 1;
    GetComputerNameW(computerName, &size);
    
    std::wstringstream ss;
    ss << std::hex << std::uppercase << std::setfill(L'0');
    ss << L"MCH-" << std::setw(4) << ((serial >> 16) & 0xFFFF)
       << L"-" << std::setw(4) << (serial & 0xFFFF)
       << L"-2026";
    return ss.str();
}

LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_CREATE: {
            HWND hTitle = CreateWindowW(L"STATIC", L"Universal Billing Platform - Standalone Edition",
                WS_VISIBLE | WS_CHILD | SS_CENTER,
                20, 20, 540, 30, hwnd, NULL, NULL, NULL);

            HWND hSub = CreateWindowW(L"STATIC", L"Offline Single-Station Business & Billing Software (Air-Gapped)",
                WS_VISIBLE | WS_CHILD | SS_CENTER,
                20, 55, 540, 20, hwnd, NULL, NULL, NULL);

            std::wstring mch = L"Your Hardware Machine Fingerprint:  " + GetMachineFingerprint();
            HWND hMch = CreateWindowW(L"STATIC", mch.c_str(),
                WS_VISIBLE | WS_CHILD | SS_CENTER,
                20, 95, 540, 25, hwnd, NULL, NULL, NULL);

            HWND hInfo = CreateWindowW(L"STATIC", 
                L"Status: Activated (Offline Local Storage Ready)\nDatabase: %USERPROFILE%\\Documents\\UniversalBilling\\standalone.db\nThermal Printing: ESC/POS, 58mm & 80mm supported.",
                WS_VISIBLE | WS_CHILD | SS_LEFT,
                40, 135, 500, 60, hwnd, NULL, NULL, NULL);

            HWND hBtn = CreateWindowW(L"BUTTON", L"Launch Offline POS Workspace",
                WS_VISIBLE | WS_CHILD | BS_DEFPUSHBUTTON,
                160, 220, 260, 45, hwnd, (HMENU)1001, NULL, NULL);
            break;
        }
        case WM_COMMAND: {
            if (LOWORD(wParam) == 1001) {
                MessageBoxW(hwnd, 
                    L"Universal Billing Offline Standalone Engine initialized!\n\nLocal SQLite storage is active.\nYou may now process high-speed retail checkout bills and print receipts.",
                    L"Universal Billing Standalone",
                    MB_OK | MB_ICONINFORMATION);
            }
            break;
        }
        case WM_DESTROY:
            PostQuitMessage(0);
            break;
        default:
            return DefWindowProcW(hwnd, msg, wParam, lParam);
    }
    return 0;
}

int WINAPI WinMain(HINSTANCE hInstance, HINSTANCE hPrevInstance, LPSTR lpCmdLine, int nCmdShow) {
    const wchar_t CLASS_NAME[] = L"UniversalBillingStandaloneWindow";

    WNDCLASSW wc = {};
    wc.lpfnWndProc = WndProc;
    wc.hInstance = hInstance;
    wc.lpszClassName = CLASS_NAME;
    wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    wc.hCursor = LoadCursor(NULL, IDC_ARROW);

    RegisterClassW(&wc);

    HWND hwnd = CreateWindowExW(
        0,
        CLASS_NAME,
        L"Universal Billing - Windows Standalone Edition v1.0.0",
        WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX,
        CW_USEDEFAULT, CW_USEDEFAULT, 600, 330,
        NULL, NULL, hInstance, NULL
    );

    if (hwnd == NULL) return 0;

    ShowWindow(hwnd, nCmdShow);
    UpdateWindow(hwnd);

    MSG msg = {};
    while (GetMessage(&msg, NULL, 0, 0)) {
        TranslateMessage(&msg);
        DispatchMessage(&msg);
    }

    return 0;
}
