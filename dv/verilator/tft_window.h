#pragma once

#include "ili9486_panel.h"

#include <algorithm>
#include <stdexcept>
#include <vector>

#ifdef _WIN32
#include <windows.h>

// Desktop window showing what the shield's glass would show. It runs its own
// message loop so the simulation never waits on the UI. Window layout goes
// through panel_rect() so board controls can be placed around the panel later.
class TftWindow {
    static constexpr int scale = 2, bezel = 16;
    static constexpr unsigned pixel_count = Ili9486Panel::width * Ili9486Panel::height;
    CRITICAL_SECTION lock;
    std::vector<uint32_t> pixels, staging;
    HANDLE thread = nullptr, ready = nullptr;
    HWND hwnd = nullptr;
    volatile LONG open = 0;

    static RECT panel_rect(const RECT& client) {
        // Keep the panel's 3:2 aspect ratio, centered inside the bezel.
        const LONG w = (std::max)(LONG(1), client.right - 2 * bezel);
        const LONG h = (std::max)(LONG(1), client.bottom - 2 * bezel);
        LONG pw = w, ph = w * LONG(Ili9486Panel::height) / LONG(Ili9486Panel::width);
        if (ph > h) {
            ph = h;
            pw = h * LONG(Ili9486Panel::width) / LONG(Ili9486Panel::height);
        }
        const LONG x = (client.right - pw) / 2, y = (client.bottom - ph) / 2;
        return RECT{x, y, x + pw, y + ph};
    }

    void paint() {
        PAINTSTRUCT paint;
        const HDC dc = BeginPaint(hwnd, &paint);
        RECT client;
        GetClientRect(hwnd, &client);
        const RECT glass = panel_rect(client);
        BITMAPINFO info{};
        info.bmiHeader.biSize = sizeof(info.bmiHeader);
        info.bmiHeader.biWidth = Ili9486Panel::width;
        info.bmiHeader.biHeight = -LONG(Ili9486Panel::height); // Top-down rows.
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        info.bmiHeader.biCompression = BI_RGB;
        SetStretchBltMode(dc, COLORONCOLOR);
        EnterCriticalSection(&lock);
        StretchDIBits(dc, glass.left, glass.top, glass.right - glass.left, glass.bottom - glass.top,
                      0, 0, Ili9486Panel::width, Ili9486Panel::height, pixels.data(), &info,
                      DIB_RGB_COLORS, SRCCOPY);
        LeaveCriticalSection(&lock);
        ExcludeClipRect(dc, glass.left, glass.top, glass.right, glass.bottom);
        const HBRUSH frame = CreateSolidBrush(RGB(24, 24, 28));
        FillRect(dc, &client, frame);
        DeleteObject(frame);
        EndPaint(hwnd, &paint);
    }

    static LRESULT CALLBACK proc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
        auto* self = reinterpret_cast<TftWindow*>(GetWindowLongPtrW(window, GWLP_USERDATA));
        switch (message) {
        case WM_NCCREATE:
            SetWindowLongPtrW(window, GWLP_USERDATA,
                              LONG_PTR(reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams));
            break;
        case WM_ERASEBKGND:
            return 1;
        case WM_PAINT:
            if (self) {
                self->paint();
                return 0;
            }
            break;
        case WM_SIZE:
            InvalidateRect(window, nullptr, FALSE);
            return 0;
        case WM_CLOSE:
            if (self) InterlockedExchange(&self->open, 0);
            DestroyWindow(window);
            return 0;
        case WM_DESTROY:
            PostQuitMessage(0);
            return 0;
        default:
            break;
        }
        return DefWindowProcW(window, message, wparam, lparam);
    }

    static DWORD WINAPI run(void* parameter) {
        auto* self = static_cast<TftWindow*>(parameter);
        const HINSTANCE instance = GetModuleHandleW(nullptr);
        WNDCLASSW type{};
        type.lpfnWndProc = proc;
        type.hInstance = instance;
        type.hCursor = LoadCursorW(nullptr, MAKEINTRESOURCEW(32512)); // IDC_ARROW
        type.lpszClassName = L"De10SimTft";
        RegisterClassW(&type);
        const DWORD style = WS_OVERLAPPEDWINDOW;
        RECT size{0, 0, LONG(Ili9486Panel::width) * scale + 2 * bezel,
                  LONG(Ili9486Panel::height) * scale + 2 * bezel};
        AdjustWindowRect(&size, style, FALSE);
        self->hwnd = CreateWindowExW(0, type.lpszClassName, L"Waveshare 3.5\" TFT (DE10-Nano simulator)",
                                     style, CW_USEDEFAULT, CW_USEDEFAULT, size.right - size.left,
                                     size.bottom - size.top, nullptr, nullptr, instance, self);
        if (self->hwnd) {
            InterlockedExchange(&self->open, 1);
            ShowWindow(self->hwnd, SW_SHOWNOACTIVATE);
        }
        SetEvent(self->ready);
        if (!self->hwnd) return 1;
        MSG message;
        while (GetMessageW(&message, nullptr, 0, 0) > 0) {
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
        return 0;
    }

public:
    TftWindow() : pixels(pixel_count, 0xffffff), staging(pixel_count) {
        InitializeCriticalSection(&lock);
        ready = CreateEventW(nullptr, TRUE, FALSE, nullptr);
        thread = ready ? CreateThread(nullptr, 0, run, this, 0, nullptr) : nullptr;
        if (thread) WaitForSingleObject(ready, INFINITE);
        if (!thread || !is_open()) {
            close();
            throw std::runtime_error("Cannot open the display window");
        }
    }

    TftWindow(const TftWindow&) = delete;
    TftWindow& operator=(const TftWindow&) = delete;

    ~TftWindow() { close(); }

private:
    void close() {
        if (thread) {
            if (is_open()) PostMessageW(hwnd, WM_CLOSE, 0, 0);
            WaitForSingleObject(thread, INFINITE);
            CloseHandle(thread);
            thread = nullptr;
        }
        if (ready) CloseHandle(ready);
        ready = nullptr;
        DeleteCriticalSection(&lock);
    }

public:
    bool is_open() const { return InterlockedCompareExchange(const_cast<volatile LONG*>(&open), 0, 0) != 0; }

    void show(const Ili9486Panel& panel) {
        panel.render(staging.data());
        EnterCriticalSection(&lock);
        pixels.swap(staging);
        LeaveCriticalSection(&lock);
        InvalidateRect(hwnd, nullptr, FALSE);
    }

    // Block until the user closes the window.
    void wait_closed() {
        if (thread) WaitForSingleObject(thread, INFINITE);
    }
};
#else
class TftWindow {
public:
    TftWindow() { throw std::runtime_error("--display is only supported on Windows"); }
    bool is_open() const { return false; }
    void show(const Ili9486Panel&) {}
    void wait_closed() {}
};
#endif
