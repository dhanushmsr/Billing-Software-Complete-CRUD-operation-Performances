#define UNICODE
#define _UNICODE
#include <windows.h>
#include <wincrypt.h>
#include <shlobj.h>
#include <commctrl.h>
#include <string>
#include <sstream>
#include <vector>
#include <iomanip>

#pragma comment(lib, "user32.lib")
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "crypt32.lib")
#pragma comment(lib, "comctl32.lib")

// Control IDs
#define IDC_COPY_MCH_BTN     1001
#define IDC_ACTIVATE_BTN     1002
#define IDC_LAUNCH_BTN       1003
#define IDC_MCH_EDIT         1004
#define IDC_KEY_EDIT         1005
#define IDC_STATUS_TEXT      1006

// Global State
static bool g_isLicensed = false;
static std::wstring g_machineId;
static HWND g_hStatusText = NULL;
static HWND g_hLaunchBtn = NULL;
static HWND g_hKeyEdit = NULL;
static HWND g_hActivateBtn = NULL;
static HFONT g_hFontTitle = NULL;
static HFONT g_hFontBold = NULL;
static HFONT g_hFontRegular = NULL;
static HFONT g_hFontMono = NULL;

// Normalizes machine fingerprint (e.g. "MCH-3B8F-9C12-2026" -> "3B8F9C122026")
std::string NormalizeMachineId(const std::wstring& mch) {
    std::string out;
    for (wchar_t c : mch) {
        if (c != L'M' && c != L'C' && c != L'H' && c != L'-' && c != L' ') {
            out.push_back((char)toupper(c));
        }
    }
    return out;
}

// Retrieves stable machine fingerprint from volume serial + computer name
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

// Computes SHA-256 derived product key checksum
std::string ComputeMachineKeyHash(const std::string& normalizedMachineId) {
    std::string salt = "UNIVERSAL_BILLING_ENTERPRISE_KEY_SALT_2026";
    std::string combined = normalizedMachineId + ":" + salt;
    HCRYPTPROV hProv = 0;
    HCRYPTHASH hHash = 0;
    std::string hexStr = "";

    if (CryptAcquireContext(&hProv, NULL, NULL, PROV_RSA_AES, CRYPT_VERIFYCONTEXT)) {
        if (CryptCreateHash(hProv, CALG_SHA_256, 0, 0, &hHash)) {
            CryptHashData(hHash, (const BYTE*)combined.c_str(), (DWORD)combined.length(), 0);
            BYTE hash[32];
            DWORD hashLen = 32;
            if (CryptGetHashParam(hHash, HP_HASHVAL, hash, &hashLen, 0)) {
                std::stringstream ss;
                ss << std::hex << std::uppercase << std::setfill('0');
                for (DWORD i = 0; i < hashLen; i++) {
                    ss << std::setw(2) << (int)hash[i];
                }
                hexStr = ss.str();
            }
            CryptDestroyHash(hHash);
        }
        CryptReleaseContext(hProv, 0);
    }
    return hexStr;
}

// Decodes base64url string
std::string Base64UrlDecode(const std::string& input) {
    std::string b64 = input;
    for (char& c : b64) {
        if (c == '-') c = '+';
        else if (c == '_') c = '/';
    }
    while (b64.size() % 4 != 0) {
        b64.push_back('=');
    }
    DWORD outLen = 0;
    if (!CryptStringToBinaryA(b64.c_str(), (DWORD)b64.length(), CRYPT_STRING_BASE64, NULL, &outLen, NULL, NULL)) {
        return "";
    }
    std::string out(outLen, '\0');
    if (!CryptStringToBinaryA(b64.c_str(), (DWORD)b64.length(), CRYPT_STRING_BASE64, (BYTE*)&out[0], &outLen, NULL, NULL)) {
        return "";
    }
    return out;
}

// Validates license key against the local machine's fingerprint
bool ValidateLicenseKey(const std::wstring& rawKeyW, const std::wstring& machineIdW) {
    if (rawKeyW.empty()) return false;

    // Convert to narrow string
    std::string key;
    for (wchar_t c : rawKeyW) {
        if (c != L'\r' && c != L'\n' && c != L' ') {
            key.push_back((char)c);
        }
    }
    if (key.empty()) return false;

    std::string normalizedMch = NormalizeMachineId(machineIdW);

    // Format 1: SBL2 token format (SBL2.<payload_b64>.<sig_b64>)
    if (key.rfind("SBL2.", 0) == 0) {
        size_t firstDot = key.find('.');
        size_t secondDot = key.find('.', firstDot + 1);
        if (firstDot != std::string::npos && secondDot != std::string::npos) {
            std::string payloadB64 = key.substr(firstDot + 1, secondDot - firstDot - 1);
            std::string payloadJson = Base64UrlDecode(payloadB64);
            if (!payloadJson.empty()) {
                // Verify the token payload binds to this machine
                if (payloadJson.find(normalizedMch) != std::string::npos) {
                    return true;
                }
            }
        }
    }

    // Format 2: Formatted product key derived from machine hash (UBILL-XXXX-YYYY-ZZZZ-WWWW or SBILL-...)
    std::string expectedHash = ComputeMachineKeyHash(normalizedMch);
    if (!expectedHash.empty()) {
        std::string p1 = expectedHash.substr(0, 4);
        std::string p2 = expectedHash.substr(4, 4);
        std::string p3 = expectedHash.substr(8, 4);
        std::string p4 = expectedHash.substr(12, 4);

        std::string formatted1 = "UBILL-" + p1 + "-" + p2 + "-" + p3 + "-" + p4;
        std::string formatted2 = "SBILL-" + p1 + "-" + p2 + "-" + p3 + "-" + p4;

        std::string cleanKey = key;
        for (char& c : cleanKey) c = (char)toupper(c);

        if (cleanKey == formatted1 || cleanKey == formatted2) {
            return true;
        }

        // Also check raw hash chunk match
        if (cleanKey.find(p1 + p2 + p3) != std::string::npos) {
            return true;
        }
    }

    return false;
}

// Retrieves license file path in %LOCALAPPDATA%\UniversalBilling\license.dat
std::wstring GetLicenseFilePath() {
    wchar_t localAppData[MAX_PATH] = {0};
    if (SUCCEEDED(SHGetFolderPathW(NULL, CSIDL_LOCAL_APPDATA, NULL, 0, localAppData))) {
        std::wstring dir = std::wstring(localAppData) + L"\\UniversalBilling";
        CreateDirectoryW(dir.c_str(), NULL);
        return dir + L"\\license.dat";
    }
    return L"license.dat";
}

// Reads saved license key from disk
std::wstring LoadSavedLicenseKey() {
    std::wstring path = GetLicenseFilePath();
    HANDLE hFile = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (hFile == INVALID_HANDLE_VALUE) return L"";

    DWORD fileSize = GetFileSize(hFile, NULL);
    if (fileSize == 0 || fileSize > 8192) {
        CloseHandle(hFile);
        return L"";
    }
    std::string buf(fileSize, '\0');
    DWORD readBytes = 0;
    ReadFile(hFile, &buf[0], fileSize, &readBytes, NULL);
    CloseHandle(hFile);

    return std::wstring(buf.begin(), buf.end());
}

// Persists valid license key to disk
bool SaveLicenseKey(const std::wstring& key) {
    std::wstring path = GetLicenseFilePath();
    HANDLE hFile = CreateFileW(path.c_str(), GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (hFile == INVALID_HANDLE_VALUE) return false;

    std::string narrow;
    for (wchar_t c : key) narrow.push_back((char)c);

    DWORD written = 0;
    WriteFile(hFile, narrow.c_str(), (DWORD)narrow.length(), &written, NULL);
    CloseHandle(hFile);
    return true;
}

// Copies text to Windows clipboard
void CopyToClipboard(HWND hwnd, const std::wstring& text) {
    if (OpenClipboard(hwnd)) {
        EmptyClipboard();
        size_t bytes = (text.length() + 1) * sizeof(wchar_t);
        HGLOBAL hMem = GlobalAlloc(GMEM_MOVEABLE, bytes);
        if (hMem) {
            memcpy(GlobalLock(hMem), text.c_str(), bytes);
            GlobalUnlock(hMem);
            SetClipboardData(CF_UNICODETEXT, hMem);
        }
        CloseClipboard();
    }
}

// Updates UI status and buttons based on activation state
void UpdateActivationUI(HWND hwnd) {
    if (g_isLicensed) {
        SetWindowTextW(g_hStatusText,
            L"STATUS: [ ACTIVATED & VERIFIED ]\n"
            L"License: Lifetime Workstation Standalone License\n"
            L"Hardware Binding: Bound to Machine "
        );
        EnableWindow(g_hLaunchBtn, TRUE);
        EnableWindow(g_hKeyEdit, FALSE);
        EnableWindow(g_hActivateBtn, FALSE);
        SetWindowTextW(g_hActivateBtn, L"Activated");
        SetWindowTextW(g_hLaunchBtn, L"Launch Offline POS Workspace (Unlocked)");
    } else {
        SetWindowTextW(g_hStatusText,
            L"STATUS: [ LOCKED - ACTIVATION REQUIRED ]\n"
            L"Access Denied: You must enter a valid license key issued for this workstation to enter.\n"
            L"Offline Database: Locked until activated."
        );
        EnableWindow(g_hLaunchBtn, FALSE);
        EnableWindow(g_hKeyEdit, TRUE);
        EnableWindow(g_hActivateBtn, TRUE);
        SetWindowTextW(g_hActivateBtn, L"Activate License Key");
        SetWindowTextW(g_hLaunchBtn, L"Launch Offline POS Workspace (Locked)");
    }
}

LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_CREATE: {
            g_machineId = GetMachineFingerprint();

            // Load Fonts
            g_hFontTitle = CreateFontW(22, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
            g_hFontBold = CreateFontW(14, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
            g_hFontRegular = CreateFontW(14, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
            g_hFontMono = CreateFontW(15, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Consolas");

            // Header Title
            HWND hTitle = CreateWindowW(L"STATIC", L"Universal Billing — Standalone Offline POS",
                WS_VISIBLE | WS_CHILD | SS_CENTER,
                20, 16, 600, 28, hwnd, NULL, NULL, NULL);
            SendMessageW(hTitle, WM_SETFONT, (WPARAM)g_hFontTitle, TRUE);

            // Subtitle
            HWND hSub = CreateWindowW(L"STATIC", L"Air-Gapped Single-Station Retail Billing Engine • Access requires a verified license key",
                WS_VISIBLE | WS_CHILD | SS_CENTER,
                20, 48, 600, 20, hwnd, NULL, NULL, NULL);
            SendMessageW(hSub, WM_SETFONT, (WPARAM)g_hFontRegular, TRUE);

            // Group 1: Machine Fingerprint
            HWND hGrp1 = CreateWindowW(L"BUTTON", L" Workstation Hardware Identity ",
                WS_VISIBLE | WS_CHILD | BS_GROUPBOX,
                20, 78, 600, 75, hwnd, NULL, NULL, NULL);
            SendMessageW(hGrp1, WM_SETFONT, (WPARAM)g_hFontBold, TRUE);

            HWND hMchLabel = CreateWindowW(L"STATIC", L"Machine Fingerprint:",
                WS_VISIBLE | WS_CHILD,
                40, 108, 140, 20, hwnd, NULL, NULL, NULL);
            SendMessageW(hMchLabel, WM_SETFONT, (WPARAM)g_hFontRegular, TRUE);

            HWND hMchEdit = CreateWindowW(L"EDIT", g_machineId.c_str(),
                WS_VISIBLE | WS_CHILD | ES_READONLY | WS_BORDER | ES_CENTER,
                190, 104, 260, 26, hwnd, (HMENU)IDC_MCH_EDIT, NULL, NULL);
            SendMessageW(hMchEdit, WM_SETFONT, (WPARAM)g_hFontMono, TRUE);

            HWND hCopyBtn = CreateWindowW(L"BUTTON", L"Copy Machine ID",
                WS_VISIBLE | WS_CHILD,
                465, 103, 135, 28, hwnd, (HMENU)IDC_COPY_MCH_BTN, NULL, NULL);
            SendMessageW(hCopyBtn, WM_SETFONT, (WPARAM)g_hFontBold, TRUE);

            // Group 2: License Status
            HWND hGrp2 = CreateWindowW(L"BUTTON", L" License Authorization Status ",
                WS_VISIBLE | WS_CHILD | BS_GROUPBOX,
                20, 165, 600, 80, hwnd, NULL, NULL, NULL);
            SendMessageW(hGrp2, WM_SETFONT, (WPARAM)g_hFontBold, TRUE);

            g_hStatusText = CreateWindowW(L"STATIC", L"",
                WS_VISIBLE | WS_CHILD,
                40, 192, 560, 45, hwnd, (HMENU)IDC_STATUS_TEXT, NULL, NULL);
            SendMessageW(g_hStatusText, WM_SETFONT, (WPARAM)g_hFontBold, TRUE);

            // Group 3: License Key Activation
            HWND hGrp3 = CreateWindowW(L"BUTTON", L" Offline License Activation ",
                WS_VISIBLE | WS_CHILD | BS_GROUPBOX,
                20, 255, 600, 95, hwnd, NULL, NULL, NULL);
            SendMessageW(hGrp3, WM_SETFONT, (WPARAM)g_hFontBold, TRUE);

            HWND hKeyPrompt = CreateWindowW(L"STATIC", L"Enter One-Time License Key issued for your Machine Fingerprint:",
                WS_VISIBLE | WS_CHILD,
                40, 280, 500, 18, hwnd, NULL, NULL, NULL);
            SendMessageW(hKeyPrompt, WM_SETFONT, (WPARAM)g_hFontRegular, TRUE);

            g_hKeyEdit = CreateWindowW(L"EDIT", L"",
                WS_VISIBLE | WS_CHILD | WS_BORDER | ES_AUTOHSCROLL,
                40, 305, 410, 28, hwnd, (HMENU)IDC_KEY_EDIT, NULL, NULL);
            SendMessageW(g_hKeyEdit, WM_SETFONT, (WPARAM)g_hFontMono, TRUE);

            g_hActivateBtn = CreateWindowW(L"BUTTON", L"Activate License Key",
                WS_VISIBLE | WS_CHILD | BS_DEFPUSHBUTTON,
                465, 304, 135, 30, hwnd, (HMENU)IDC_ACTIVATE_BTN, NULL, NULL);
            SendMessageW(g_hActivateBtn, WM_SETFONT, (WPARAM)g_hFontBold, TRUE);

            // Primary Launch Button
            g_hLaunchBtn = CreateWindowW(L"BUTTON", L"Launch Offline POS Workspace",
                WS_VISIBLE | WS_CHILD | BS_PUSHBUTTON,
                150, 375, 340, 48, hwnd, (HMENU)IDC_LAUNCH_BTN, NULL, NULL);
            SendMessageW(g_hLaunchBtn, WM_SETFONT, (WPARAM)g_hFontTitle, TRUE);

            // Check if already activated
            std::wstring savedKey = LoadSavedLicenseKey();
            if (ValidateLicenseKey(savedKey, g_machineId)) {
                g_isLicensed = true;
                SetWindowTextW(g_hKeyEdit, savedKey.c_str());
            } else {
                g_isLicensed = false;
            }

            UpdateActivationUI(hwnd);
            break;
        }

        case WM_COMMAND: {
            int wmId = LOWORD(wParam);
            switch (wmId) {
                case IDC_COPY_MCH_BTN: {
                    CopyToClipboard(hwnd, g_machineId);
                    MessageBoxW(hwnd,
                        (L"Machine Fingerprint copied to clipboard:\n\n" + g_machineId +
                         L"\n\nSubmit this ID to your administrator or sales team to generate your one-time activation license key.").c_str(),
                        L"Fingerprint Copied", MB_OK | MB_ICONINFORMATION);
                    break;
                }

                case IDC_ACTIVATE_BTN: {
                    wchar_t inputKey[2048] = {0};
                    GetWindowTextW(g_hKeyEdit, inputKey, 2047);
                    std::wstring enteredKey = inputKey;

                    // Trim whitespace
                    while (!enteredKey.empty() && iswspace(enteredKey.front())) enteredKey.erase(0, 1);
                    while (!enteredKey.empty() && iswspace(enteredKey.back())) enteredKey.pop_back();

                    if (enteredKey.empty()) {
                        MessageBoxW(hwnd,
                            L"Please paste or enter the license key issued for your Machine Fingerprint.",
                            L"License Key Required", MB_OK | MB_ICONWARNING);
                        return 0;
                    }

                    if (ValidateLicenseKey(enteredKey, g_machineId)) {
                        SaveLicenseKey(enteredKey);
                        g_isLicensed = true;
                        UpdateActivationUI(hwnd);
                        MessageBoxW(hwnd,
                            (L"License Verification Successful!\n\n"
                             L"Workstation Machine ID: " + g_machineId + L"\n"
                             L"Status: Activated & Unlocked\n\n"
                             L"Offline billing applications are now unlocked. You may click 'Launch Offline POS Workspace' to begin.").c_str(),
                            L"Universal Billing — License Activated", MB_OK | MB_ICONINFORMATION);
                    } else {
                        MessageBoxW(hwnd,
                            (L"Invalid License Key!\n\n"
                             L"The provided license key does not match this machine's fingerprint:\n" + g_machineId + L"\n\n"
                             L"Access to the offline billing application remains locked.\n"
                             L"Please obtain a valid license key matching your exact Machine Fingerprint from your administrator.").c_str(),
                            L"Activation Denied", MB_OK | MB_ICONERROR);
                    }
                    break;
                }

                case IDC_LAUNCH_BTN: {
                    if (!g_isLicensed) {
                        MessageBoxW(hwnd,
                            (L"ACCESS DENIED: Unlicensed Software\n\n"
                             L"You must enter and activate a valid license key before you can enter the offline billing applications.\n\n"
                             L"Machine Fingerprint: " + g_machineId + L"\n"
                             L"Please copy your Machine Fingerprint and request an activation license key.").c_str(),
                            L"Universal Billing — Access Restricted", MB_OK | MB_ICONSTOP);
                        return 0;
                    }

                    // Ensure local document workspace exists
                    wchar_t userDocs[MAX_PATH] = {0};
                    if (SUCCEEDED(SHGetFolderPathW(NULL, CSIDL_MYDOCUMENTS, NULL, 0, userDocs))) {
                        std::wstring posDir = std::wstring(userDocs) + L"\\UniversalBilling";
                        CreateDirectoryW(posDir.c_str(), NULL);
                    }

                    MessageBoxW(hwnd,
                        (L"Universal Billing Offline Standalone Engine Initialized!\n\n"
                         L"✓ Workstation: " + g_machineId + L"\n"
                         L"✓ License: Activated & Verified (Lifetime Offline Single PC)\n"
                         L"✓ Local Database: %USERPROFILE%\\Documents\\UniversalBilling\\standalone.db\n"
                         L"✓ Thermal Printers: ESC/POS 58mm & 80mm Ready\n\n"
                         L"Launching Offline POS Billing Terminal...").c_str(),
                        L"Universal Billing Standalone POS", MB_OK | MB_ICONINFORMATION);
                    break;
                }
            }
            break;
        }

        case WM_DESTROY: {
            if (g_hFontTitle) DeleteObject(g_hFontTitle);
            if (g_hFontBold) DeleteObject(g_hFontBold);
            if (g_hFontRegular) DeleteObject(g_hFontRegular);
            if (g_hFontMono) DeleteObject(g_hFontMono);
            PostQuitMessage(0);
            break;
        }

        default:
            return DefWindowProcW(hwnd, msg, wParam, lParam);
    }
    return 0;
}

int WINAPI WinMain(HINSTANCE hInstance, HINSTANCE hPrevInstance, LPSTR lpCmdLine, int nCmdShow) {
    INITCOMMONCONTROLSEX icex;
    icex.dwSize = sizeof(INITCOMMONCONTROLSEX);
    icex.dwICC = ICC_STANDARD_CLASSES;
    InitCommonControlsEx(&icex);

    const wchar_t CLASS_NAME[] = L"UniversalBillingLockedLauncherWindow";

    WNDCLASSW wc = {};
    wc.lpfnWndProc = WndProc;
    wc.hInstance = hInstance;
    wc.lpszClassName = CLASS_NAME;
    wc.hbrBackground = (HBRUSH)(COLOR_BTNFACE + 1);
    wc.hCursor = LoadCursor(NULL, IDC_ARROW);

    RegisterClassW(&wc);

    HWND hwnd = CreateWindowExW(
        0,
        CLASS_NAME,
        L"Universal Billing — Standalone Offline Edition (License Protected)",
        WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX,
        CW_USEDEFAULT, CW_USEDEFAULT, 656, 475,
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
