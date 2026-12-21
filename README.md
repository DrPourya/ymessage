<div dir="rtl">

# وای مسیج (ymessage)

تماس‌ها، پیامک‌ها و مخاطبین گوشی اندرویدی‌ات روی آیفون و مک، با اتصال رمزنگاری‌شده و بدون سرور واسط.

- سایت و دانلود: https://ymessage.online
- راهنمای نصب: https://ymessage.online/guide/

## پوشه‌ها

| پوشه | محتوا |
| --- | --- |
| `android` | برنامه‌ی اندروید |
| `ios` | برنامه‌ی آیفون و مک |
| `protocol` | پروتکل ارتباط بین دو گوشی |

## ساخت برنامه

اندروید (JDK 17):

```sh
cd android && ./gradlew :app:assembleRelease
```

آیفون و مک (Xcode): فایل `ios/Config/Local.xcconfig.example` را با نام `Local.xcconfig` کپی کن، شناسه‌ی تیم خودت را بگذار و `ios/ymessage.xcodeproj` را باز کن.

---

<sub>Based on <a href="https://github.com/amirwmr/tether">Tether</a> (MIT), optimized. See <a href="LICENSE">LICENSE</a> and <a href="NOTICE">NOTICE</a>.</sub>

</div>
