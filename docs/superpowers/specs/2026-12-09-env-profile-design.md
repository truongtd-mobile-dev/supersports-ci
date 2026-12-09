# Thiết kế: input `env_profile` cho build staging với env khác

Ngày 09/12/2026. Trạng thái: chờ Aiden duyệt.

## Vì sao làm

Cần test riêng một nhánh tính năng (loyalty) với bộ env khác staging hiện tại, nhưng vẫn là app staging: cùng bundle id, cùng Firebase, cùng chữ ký. Cần ra file APK và IPA ad-hoc cho case này, cộng thêm một APK chạy được trên máy ảo.

## Hiện trạng đã kiểm

- `app.config.js` chọn file env chỉ theo `APP_VARIANT` (STAGING đọc `.env.stg`). Mọi thứ khác (bundle id, Firebase, Insider) rẽ nhánh theo `APP_VARIANT`, không theo tên file env.
- CI lấy env từ Passbolt trong action `setup-env`, chỉ biết hai resource là staging và production.
- Lane `maestro` trong Fastfile (app repo) đã nhận `env`. `apk_test` build ABI arm64 và x86_64 nên chạy được trên emulator. `simulator_test` build `.app` cho simulator. Chỉ có `maestro.yml` đang ghim cứng `environment: live`.
- Lane `apk` staging chỉ build arm64-v8a, không dành cho emulator x86_64.

## Mục tiêu

- Chọn được profile env lúc dispatch, mặc định là hành vi hiện tại.
- Profile `loyalty` lấy env từ một Passbolt resource riêng, ghi ra `.env.stg`, build như staging.
- Ra được: APK và IPA ad-hoc (qua `internal-testing.yml`), và APK x86_64/arm64 cùng `.app` simulator (qua `maestro.yml`).

## Không làm

- Không sửa repo app (`app.config.js`, `passbolt-env.ts`, Fastfile).
- Không cho profile khác `default` đi cùng `environment: live`, TestFlight hay AAB.
- Không đổi bundle id, Firebase hay tên app.
- Không tạo Passbolt resource và không thêm secret GitHub. Aiden tự làm.

## Các cách đã cân nhắc

1. Chỉ sửa repo CI: thêm input, đổi resource Passbolt theo profile. Đã chọn.
2. Sửa cả repo app: thêm `APP_ENV_FILE=.env.loyalty`. Đúng tên file nhưng đụng nhiều file và phải cập nhật hash cache lẫn test. Bỏ.
3. Overlay: resource chỉ chứa key khác biệt rồi trộn lên `.env.stg`. Hết lệch key nhưng thêm logic merge. Bỏ.

## Thiết kế

**Input mới.** `env_profile` là ô chọn (`default`, `loyalty`) trong `internal-testing.yml` và `maestro.yml`. Mặc định `default`.

**`maestro.yml`.** Thêm input `environment` (staging hoặc live, mặc định live để không đổi thói quen cũ), truyền cả hai xuống `_android.yml` và `_ios_simulator.yml`.

**Chọn resource.** Workflow gọi truyền thêm resource id cho profile, lấy từ secret `PASSBOLT_RESOURCE_ID_LOYALTY`. `setup-env` thêm một input tùy chọn `passbolt-resource-id-override`. Khi có giá trị và env là staging thì dùng nó thay cho resource staging; script `passbolt-env.ts` vẫn ghi ra `.env.stg` như cũ.

**Chặn dùng sai.** Nếu `env_profile` khác `default` mà `environment` là live thì workflow dừng ngay với thông báo rõ. Nếu profile loyalty mà secret chưa có thì dừng với lỗi nói thiếu secret nào, không âm thầm quay về staging thường.

**Drift check.** Bước so key với baseline `ENV_FILE` được bỏ qua khi có override, vì env loyalty vốn khác staging và sẽ báo drift giả lên Mattermost mỗi lần build.

**Phân biệt artifact và hàng đợi.**
- Tên artifact backup chèn thêm profile, ví dụ `android-apk-staging-loyalty-<run_id>`.
- Nhóm concurrency của `internal-testing.yml` và `maestro.yml` chèn thêm profile, để build loyalty và staging thường trên cùng branch không xếp hàng chờ nhau.

**Cache.** Không phải đổi. Key cache Android hash nội dung `.env.stg`, còn cache iOS tính theo nội dung, nên env loyalty tự ra cache riêng.

**README.** Ghi thêm cách chọn `env_profile` và secret `PASSBOLT_RESOURCE_ID_LOYALTY`.

## Để người làm quyết

- Tên chính xác của input và nhãn lựa chọn.
- Cách đặt thông báo lỗi.

## Rủi ro đã biết

- Resource loyalty phải là bản env đầy đủ. Khi staging thêm key mới thì phải thêm sang loyalty, nếu không build sẽ thiếu key (app đã có guard `env.required.js` nên sẽ báo lỗi sớm khi prebuild).
- Thông báo Mattermost và tên file trên Drive/Diawi do Fastfile bên repo app tạo, chưa ghi profile. Chỉ tên artifact backup của GitHub được phân biệt.
- Cài bản loyalty lên máy đang có staging sẽ ghi đè lên nhau vì cùng bundle id. Đây là ý muốn.
