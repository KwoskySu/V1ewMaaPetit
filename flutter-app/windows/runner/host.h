#pragma once
#include <windows.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <memory>

class Host {
 public:
  inline static bool check=false, background=false;
  Host(HWND window, flutter::BinaryMessenger* messenger);
  ~Host();
  bool has_tray() const { return tray_; }
  bool message(UINT type,WPARAM wp,LPARAM lp);
 private:
  void notify(const char* op);
  void show();
  void install_tray();
  HWND window_;
  bool tray_=false, capturing_=false, quitting_=false;
  UINT recovered_=0;
  HANDLE addressWatcher_=nullptr;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
};
