# Đóng góp cho MKey

Cảm ơn bạn đã quan tâm tới MKey! Mọi đóng góp đều được hoan nghênh — sửa lỗi,
thêm tính năng, cải thiện giao diện hay tài liệu.

## Quy trình

1. **Fork** repo này về tài khoản của bạn.
2. Tạo nhánh mới: `git checkout -b ten-tinh-nang`.
3. Commit thay đổi với mô tả rõ ràng (tiếng Việt hoặc tiếng Anh đều được).
4. Push lên fork của bạn và mở **Pull Request** vào nhánh `main`.

Nếu bạn muốn được cấp quyền commit trực tiếp (collaborator), hãy mở một issue
giới thiệu bản thân hoặc liên hệ chủ repo.

## Chuẩn bị môi trường

- macOS 14+ và Xcode 16+ (đã kiểm thử với Xcode 26 trên macOS 26).
- Cài [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`.

```bash
git clone https://github.com/maclifevn/mkey.git
cd mkey
xcodegen generate
open mkey.xcodeproj
```

> File `mkey.xcodeproj` được sinh tự động từ `project.yml`, nên **không** commit
> nó. Khi thêm/bớt file nguồn, chỉ cần chạy lại `xcodegen generate`.

## Cấu trúc mã

| Thư mục | Nội dung |
|---|---|
| `Sources/Engine` | Engine gõ tiếng Việt C++ (kế thừa OpenKey, **không sửa trừ khi cần**) |
| `Sources/Platform` | Cầu nối ObjC++: `MKEngineHook.mm` (CGEventTap), `MKBridge` (facade cho Swift) |
| `Sources/App` | Giao diện SwiftUI: menu bar, cửa sổ cài đặt, `AppState` |
| `Sources/Support` | Info.plist, entitlements, bridging header, asset icon, `Localizable.xcstrings` |
| `scripts/make_icon.swift` | Sinh app icon từ logo |

## Chuỗi giao diện và bản dịch

Giao diện viết bằng tiếng Việt; chuỗi tiếng Việt chính là khoá tra cứu, bản dịch
tiếng Anh nằm trong `Sources/Support/Localizable.xcstrings`.

- Chuỗi literal trong `Text`, `Button`, `Toggle`, `Section`… tự được dịch.
- Chuỗi đưa qua biến `String` (thông báo, `NSAlert`, trạng thái…) phải bọc
  `String(localized: "…")`. Số nguyên cần hiện nguyên dạng (PID, kích thước)
  thì chèn dưới dạng `String(n)` để không bị thêm dấu phân cách hàng nghìn.
- Build trong Xcode sẽ thêm khoá mới vào catalog; chỉ cần điền bản dịch tiếng Anh.
  Chuỗi chưa dịch vẫn hiện tiếng Việt.
- MKey luôn chạy tiếng Việt, kể cả khi macOS dùng tiếng Anh (`AppLanguage.applyAtLaunch()`);
  tiếng Anh chỉ bật khi người dùng chọn English. Để thử nhanh giao diện tiếng Anh,
  chạy app với tham số `-AppleLanguages '(en)'`.

## Giấy phép

MKey kế thừa engine từ OpenKey nên toàn bộ dự án phát hành theo **GPL v3**.
Khi đóng góp, bạn đồng ý rằng phần đóng góp của mình cũng theo giấy phép này.
