# Tự bật LDAC trên SonyBridge với WF-1000XM5

Ghi chú trước khi triển khai Smart Auto LDAC. Quyết định hiện hành được ghi trong [ADR 0001](adr/0001-use-a-core-audio-process-tap-for-ldac.md).

Đối chiếu mã SonyBridge tại `e7005d6` với tài liệu của Sony và Apple. Đây là phân tích mã và tài liệu. Các con số đo trên tai nghe khác trong chú thích của mã nguồn không phải kết quả đo trên WF-1000XM5.

## Khi nào tai nghe nhận LDAC?

- **Cài đặt trên tai nghe quyết định khả năng dùng LDAC.** Theo [Sony, Supported codecs](https://helpguide.sony.net/mdr/2963/v1/en/contents/TP1000781984.html), cần chọn *Prioritize Sound Quality* trong Sony | Sound Connect. Ở chế độ mặc định *Prioritize Stable Connection*, WF-1000XM5 không phát LDAC. Classic Audio qua A2DP hỗ trợ SBC, AAC và LDAC. Đường LE Audio dùng LC3. Không có aptX hoặc aptX HD trong danh sách của mẫu này.
- **Auto trong bộ chọn codec chỉ quyết định thứ tự ưu tiên.** SonyBridge ưu tiên LDAC trước các codec còn lại khi mở phiên. Khi chọn riêng LDAC, ứng dụng kiểm tra tai nghe có quảng bá codec đó không. Chỉ nên hiển thị LDAC đang phát sau khi nhận cấu hình và trạng thái truyền thật. Việc thấy AAC trước khi bật phiên không đủ kết luận tai nghe thiếu LDAC. Xem [LDACPlayback.m](../Client/macos/LDAC/LDACPlayback.m#L162-L275) và [ADR 0001](adr/0001-use-a-core-audio-process-tap-for-ldac.md).
- **990 kbps không phải con số cố định.** Sony công bố mức cao nhất 990 kbps cho 48/96 kHz và 909 kbps cho 44,1/88,2 kHz. Tần số lấy mẫu, tốc độ truyền hiện tại và codec là ba thông số khác nhau. Xem [Sony, Supported codecs](https://helpguide.sony.net/mdr/2963/v1/en/contents/TP1000781984.html) và [cách ứng dụng chọn tần số](../Client/macos/LDAC/Engine/A2DPSource.m#L1390-L1505).

### Pin tai nghe khi phát nhạc

| Điều kiện | LDAC tối đa | AAC tối đa |
|---|---:|---:|
| Bật chống ồn hoặc âm thanh môi trường | 5 giờ | 8 giờ |
| Tắt cả hai | 8 giờ | 12 giờ |

[Sony, Available operating time](https://helpguide.sony.net/mdr/2963/v1/en/contents/TP1000781965.html) công bố thời lượng khi phát nhạc từ pin đầy. Không thể suy từ bảng này ra mức hao pin khi tạm dừng, khi chỉ giữ kết nối hoặc mức tiêu thụ của Mac. EQ, DSEE Extreme và Speak-to-Chat còn có thể làm ngắn thời lượng.

## Multipoint và quyền phát

[Sony mô tả hai kết nối đồng thời](https://helpguide.sony.net/mdr/2963/v1/en/contents/TP1001106282.html) nhưng nguồn phát trước có thể tiếp tục giữ quyền phát. [Ngay cả tín hiệu im lặng cũng có thể chặn chuyển nguồn](https://helpguide.sony.net/mdr/2963/v1/en/contents/TP1000780030.html). Sony cũng ghi nhận [nguy cơ gián đoạn cao hơn khi dùng multipoint](https://helpguide.sony.net/mdr/2963/v1/en/contents/TP1000779959.html). Những tài liệu này chưa đủ để kết luận mọi cấu hình multipoint đều cho phép hoặc đều cấm LDAC. Cần đọc codec đã thương lượng khi cả điện thoại và Mac thực sự kết nối.

Trong SonyBridge, [điều kiện bật thủ công](../Client/macos/HeadphonesModel.swift#L164-L173) chặn khi biết nguồn khác đang được ghim. Điều kiện này vẫn có thể đúng lúc [chưa đọc xong multipoint](../Client/macos/HeadphonesModel.swift#L109-L115), hoặc khi điện thoại đang phát nhưng chưa ghim. Khi đã có dữ liệu, [ứng dụng dừng phiên nếu nhận ra nguồn khác](../Client/macos/HeadphonesModel.swift#L537-L555). Khi thay đổi đến từ ngoài ứng dụng, [vòng đọc nền](../Client/macos/HeadphonesModel.swift#L615-L627) thử đọc lại khoảng 10 giây một lần nếu kênh điều khiển còn sống, có danh sách thiết bị và không bận. Đây không phải thời hạn đảm bảo. Lệnh chuyển nguồn ngay trong SonyBridge có [đường dừng riêng](../Client/macos/HeadphonesModel.swift#L516-L525).

**Hệ quả thiết kế.** Với hai nguồn, cần đọc mới quyền phát trước khi tự mở phiên và xác nhận Mac là nguồn mong muốn. Nếu dữ liệu thiếu, nên giữ chế độ thủ công. Không suy quyền phát từ việc Bluetooth đã kết nối, từ một thông báo âm thanh trên Mac hoặc từ việc điện thoại tạm im lặng.

## Micro và cuộc gọi

[Apple giải thích](https://support.apple.com/en-ie/102217) chế độ Bluetooth hai chiều khi dùng micro tai nghe làm giảm chất lượng phát. SonyBridge còn chủ động [giữ kênh HFP bằng một gateway tối giản](../Client/macos/LDAC/Engine/HandsfreeGateway.h#L1-L4) và [ngăn macOS chuyển mặc định sang thiết bị thoại](../Client/macos/LDAC/Engine/HeadsetAudioGuard.h#L1-L6). Gateway không xử lý âm thanh cuộc gọi hoặc micro. Muốn dùng micro WF-1000XM5 trên Mac phải dừng phiên và chờ macOS lấy lại thiết bị. Có thể chọn micro khác cho ứng dụng họp nếu ứng dụng cho phép. Điều này không chứng minh cuộc gọi trên điện thoại thứ hai luôn bị chặn.

**Không thể hứa chuyển tức thì khi vào họp.** Trong nhánh trả tai nghe về macOS, [mã dừng](../Client/macos/LDAC/Engine/A2DPSource.m#L2223-L2262) có thể ngắt rồi yêu cầu nối lại Bluetooth, đợi liên kết cũ hạ tối đa khoảng 5 giây, hẹn yêu cầu kết nối sau 1 giây và chờ thêm 3 giây trước bước hoàn tất. Đây là thời gian trong logic dọn phiên, không phải số giây mất tiếng đã đo. Nếu macOS không xuất bản micro trong phiên, chỉ theo dõi sự kiện mở micro đó có thể không đủ để nhận biết ý định vào họp.

## Thu âm thanh hệ thống, trạng thái im lặng và đường ra

- **Core Audio tap.** [Apple yêu cầu quyền thu âm thanh hệ thống khi bắt đầu thu lần đầu](https://developer.apple.com/documentation/CoreAudio/capturing-system-audio-with-core-audio-taps). [SonyBridge tạo tap stereo toàn hệ thống](../Client/macos/LDAC/Engine/SystemAudio.m#L48-L110) với danh sách loại trừ trống và tắt tiếng đường phát gốc khi tap đang thu. Tiếng thông báo hay âm thanh từ ứng dụng khác có thể đi vào cùng phiên. Cần thử riêng từng ứng dụng, đặc biệt khi người dùng chọn màn hình HDMI hoặc DAC ngoài. Việc dùng tap không đồng nghĩa với ghi âm ra tệp.
- **Driver ảo.** [Đường driver](../Client/macos/LDAC/LDACPlayback.m#L95-L111) có thể được coi là đã cài chỉ vì tệp tồn tại. [Khi mở phiên](../Client/macos/LDAC/LDACPlayback.m#L180-L220), ứng dụng đợi thiết bị xuất hiện tối đa 3 giây rồi có thể đổi đầu ra mặc định. Giá trị trả về của `SetDefaultOutput` chưa được kiểm tra. Vì thế cần xác minh đầu ra thực tế và khung PCM đến trước khi báo tự bật thành công. [Khi dừng](../Client/macos/LDAC/LDACPlayback.m#L299-L327), việc khôi phục còn phụ thuộc đầu ra hiện tại và thiết bị cũ có còn tồn tại hay không. [Lệnh tạm dừng trình phát](../Client/macos/LDAC/Engine/VirtualDeviceKeepAlive.m#L165-L202) có thể thất bại hoặc không làm im mọi ứng dụng. Cần thử nguy cơ nhạc bật ra loa ngoài khi chuyển nguồn.
- **Tạm ngừng truyền đã có sẵn.** Sau hơn [4 giây im lặng](../Client/macos/LDAC/Engine/A2DPSource.m#L97-L100), engine gửi [SUSPEND và có thể tự START khi có tiếng](../Client/macos/LDAC/Engine/A2DPSource.m#L1939-L1966). Phiên và nguồn thu vẫn tồn tại. Khi bắt đầu phát lại, engine [bỏ phần âm thanh đã đệm](../Client/macos/LDAC/Engine/A2DPSource.m#L1798-L1806) để tránh dồn dữ liệu. [Chú thích tại dropBacklog](../Client/macos/LDAC/Engine/SystemAudio.m#L306-L321) giải thích vì sao có thể hụt âm đầu. Nên thử tiếng báo ngắn, chỉ dẫn thoại và đầu câu sau khi im lặng. Không nên suy rằng nghe nhạc liên tục tốt thì thông báo ngắn cũng luôn nghe đủ.

[ADR 0001](adr/0001-use-a-core-audio-process-tap-for-ldac.md) hiện yêu cầu người dùng bật lại sau khi dừng, lỗi hoặc chuyển nguồn. Nếu bổ sung tự bật, cần phân biệt tiếp tục phiên đang tạm ngừng với tự mở một phiên mới. Hành vi thứ hai cần lựa chọn rõ ràng theo tai nghe, điều kiện về nguồn phát và cách dừng tự động khi có lỗi.

## Blue Bloom thực sự tự động hóa phần nào?

Đối chiếu ngày 17/12/2026. [Ghi chú tích hợp](../Client/macos/LDAC/README.md) chỉ đến [bedc03e](https://github.com/jonathanlu98/bluebloom/tree/bedc03e5cb25064785420257b3ea199d2542078c). Bản phát hành ổn định mới nhất tại thời điểm kiểm tra là [v1.1.2](https://github.com/jonathanlu98/bluebloom/releases/tag/v1.1.2). Nhánh [main tại 7f22a90](https://github.com/jonathanlu98/bluebloom/tree/7f22a905d7a64b78e48b23e0d9140916b8a07175) còn có các thay đổi thử nghiệm. SonyBridge đã sửa một số tệp và tự viết phần điều phối, nên phiên bản tham chiếu không mô tả toàn bộ hành vi hiện tại.

| Quyết định | Blue Bloom v1.1.2 | SonyBridge e7005d6 |
|---|---|---|
| Có nên xử lý âm thanh? | [AppModel](https://github.com/jonathanlu98/bluebloom/blob/v1.1.2/App/Sources/AppModel.swift#L399-L415) lưu lựa chọn theo thiết bị. Chế độ Automatic ưu tiên codec cao cấp, codec được chỉ định hoặc SBC XQ trong trường hợp chỉ có SBC. Có thể nhường lại macOS. | [Auto](../Client/macos/LDAC/LDACPlayback.m#L162-L177) sắp thứ tự codec trong phiên người dùng đã mở. Có thể chọn AAC hoặc SBC dù vẫn chịu các hạn chế về micro. |
| Ai khởi động phiên? | [StreamController](https://github.com/jonathanlu98/bluebloom/blob/v1.1.2/Engine/StreamController.m#L67-L81) phân biệt chờ kết nối mới và lệnh Connect chủ động. [AppModel](https://github.com/jonathanlu98/bluebloom/blob/v1.1.2/App/Sources/AppModel.swift#L298-L327) kiểm tra thiết bị, quyền sử dụng và trạng thái driver. | [HeadphonesModel](../Client/macos/HeadphonesModel.swift#L234-L259) ngắt kênh điều khiển trước khi [LDACPlayback](../Client/macos/LDAC/LDACPlayback.m#L214-L223) tạo trực tiếp A2DPSource. Không có StreamController bao ngoài. |
| Khi nào đổi đầu ra ảo? | [AppModel](https://github.com/jonathanlu98/bluebloom/blob/v1.1.2/App/Sources/AppModel.swift#L540-L565) chờ streaming hoặc idle, chỉ đổi một lần nếu được phép, tôn trọng lựa chọn sau đó của người dùng. | [LDACPlayback](../Client/macos/LDAC/LDACPlayback.m#L197-L223) đổi trước thương lượng. Khi mở lâu hoặc thất bại có thể xuất hiện khoảng im lặng. |
| Nếu phiên kết thúc? | [StreamController](https://github.com/jonathanlu98/bluebloom/blob/v1.1.2/Engine/StreamController.m#L115-L162) phân biệt trả cho hệ thống, thiết bị bận, lỗi kẹt luồng và lệnh thử lại. Thông thường chỉ chờ liên kết mới. Riêng lỗi kẹt luồng có đường nối lại sau một giây. | [LDACPlayback](../Client/macos/LDAC/LDACPlayback.m#L267-L298) gom nguyên nhân kết thúc thành trạng thái Off và thông báo lỗi. [Kết nối lại điều khiển](../Client/macos/HeadphonesModel.swift#L327-L355) không mở lại A2DP. |

### Vì sao không thể chỉ thêm một lệnh bật LDAC sau khi nhận tai nghe?

1. **Hai thời điểm kết nối khác nhau.** [Kênh điều khiển Sony](../Client/macos/HeadphonesModel.swift#L195-L212) chủ động đợi 1,5 giây. Trong khi đó [logic A2DP thụ động](../Client/macos/LDAC/Engine/A2DPSource.m#L861-L923) cần thấy liên kết hạ trước khi đón lần kết nối mới, vì macOS có thể mở kênh báo hiệu trước khi IOBluetooth báo đã kết nối. Bật `waitForLink` sau khi đã đọc được pin có thể khiến app đợi đến lần bật tai nghe tiếp theo. Đây là hành vi [được mô tả sẵn trong API](../Client/macos/LDAC/Engine/A2DPSource.h#L61-L70).
2. **Đường chủ động có thể làm rớt kết nối.** Khi macOS đã có âm thanh, [takeOverInPlace](../Client/macos/LDAC/Engine/A2DPSource.m#L492-L534) gọi `cancelConnection`. [Nếu thất bại](../Client/macos/LDAC/Engine/A2DPSource.m#L606-L626), đường chủ động có thể ngắt rồi thử lại. Nếu mọi sự kiện kết nối đều kích hoạt LDAC, chính việc tiếp quản hoặc trả thiết bị có thể kích hoạt vòng lặp mới.
3. **Chờ thụ động vẫn có chi phí.** [A2DPSource](../Client/macos/LDAC/Engine/A2DPSource.m#L346-L392) thiết lập bảo vệ thiết bị mặc định và chuẩn bị nguồn thu ngay từ đầu. [Bộ hẹn giờ](../Client/macos/LDAC/Engine/A2DPSource.m#L448-L460) có chu kỳ 40 ms, [kiểm tra liên kết](../Client/macos/LDAC/Engine/A2DPSource.m#L867-L892) giới hạn ở khoảng 0,5 giây khi chờ. [Nguồn thu thực sự chạy khi bắt đầu phát](../Client/macos/LDAC/Engine/A2DPSource.m#L1756-L1768). Không nên để cả engine chạy nền chỉ để nhận tín hiệu kết nối. Chu kỳ đặt lịch không phải số lần CPU thực sự thức hay số watt tiêu thụ.
4. **Giới hạn nền tảng.** [ClassicXPC](../Client/macos/LDAC/Engine/ClassicXPC.h#L1-L2) dùng giao diện riêng của bluetoothd. [Blue Bloom](https://github.com/jonathanlu98/bluebloom/blob/7f22a905d7a64b78e48b23e0d9140916b8a07175/App/Sources/Services/Services.swift#L227-L236) đánh dấu macOS 26 và 27 là đã thử. Máy kiểm tra chạy macOS 15.7.9, đủ điều kiện tạo tap theo [kiểm tra của SonyBridge](../Client/macos/LDAC/LDACPlayback.m#L95-L100), nhưng ngoài danh sách thử nghiệm trên. Cần thử lại sau cập nhật macOS, ngủ/thức và khởi động lại dịch vụ Bluetooth.

## Những thay đổi upstream đáng ưu tiên

- **Ổn định luồng phát.** [v1.1.2](https://github.com/jonathanlu98/bluebloom/releases/tag/v1.1.2) sửa tiếng nổ lách tách khi Core Audio giao khối 50–85 ms, điều tiết gói tin và phục hồi bitrate khi nghẽn. SonyBridge dùng [timer GCD 2 ms](../Client/macos/LDAC/Engine/MediaStreamer.m#L118-L132). [Lệnh gửi](../Client/macos/LDAC/Engine/ClassicXPC.m#L390-L394) chỉ báo thành công nếu ghi đủ, trong khi [hàng đợi](../Client/macos/LDAC/Engine/MediaStreamer.m#L238-L257) giữ nguyên gói nếu lỗi. Nếu socket chỉ nhận một phần, có nguy cơ gửi lặp phần đầu. Nên chuyển [xử lý phần còn lại](https://github.com/jonathanlu98/bluebloom/blob/v1.1.2/Engine/MediaStreamer.m#L565-L585) trước và kiểm thử bằng socket giả. Chưa ghi nhận lỗi này trên WF-1000XM5 cụ thể.
- **Tần số và trình phát độc quyền.** [v1.1.1](https://github.com/jonathanlu98/bluebloom/blob/v1.1.2/CHANGELOG.md#L36-L46) thêm bộ đổi tần số cho thiết bị ảo bị trình phát giữ độc quyền. [SonyBridge](../Client/macos/LDAC/Engine/A2DPSource.m#L1395-L1466) yêu cầu tần số khớp ở đường tap và có thể hết cấu hình phù hợp. Không nên ép 96 kHz mặc định. Việc đổi tần số không khôi phục chi tiết đã mất từ nguồn.
- **Pin Mac.** [Mã driver hiện tại](../Client/macos/LDAC/Engine/SystemAudio.m#L343-L352) đặt lịch lấy mẫu mỗi 10 ms. [Nhánh main](https://github.com/jonathanlu98/bluebloom/blob/7f22a905d7a64b78e48b23e0d9140916b8a07175/Engine/SystemAudio.m#L417-L444) có khoảng lấy mẫu 20 ms và chế độ tiết kiệm 100 ms. Cần đo mức tiêu thụ và độ trễ phát lại trên cả hai đường thu trước khi áp dụng.
- **Nhiễu vô tuyến.** [Blue Bloom ghi nhận](https://github.com/jonathanlu98/bluebloom/blob/v1.1.2/CHANGELOG.md#L23-L35) quét Bluetooth và hoạt động Wi‑Fi có thể gây đứt tiếng, kể cả khi dùng Adaptive. SonyBridge [đã giảm kích thước gói trên Wi‑Fi 2,4 GHz](../Client/macos/LDAC/Engine/A2DPSource.m#L1926-L1937). [Thử nghiệm tăng ưu tiên liên kết](https://github.com/jonathanlu98/bluebloom/blob/7f22a905d7a64b78e48b23e0d9140916b8a07175/Engine/NativeWarmup.h#L1-L10) chưa có bảo đảm hiệu quả. Không nên tự tắt AirDrop, AirPlay hoặc thay đổi mạng để bật LDAC.

## Đề xuất cho SonyBridge

**Bản đầu nên nhớ lựa chọn theo tai nghe và ưu tiên giữ phiên đang tốt.** Dùng LDAC Adaptive khi người dùng chọn. Nếu không có LDAC thì để macOS xử lý AAC. Khi có hai nguồn mà app chưa biết nguồn nào đang phát, giữ nguyên đường âm thanh hiện tại. Khi Mac đã có thể phát nhưng cần ngắt liên kết để chuyển codec, đưa ra nút bật một lần. Nếu người dùng chọn chế độ tự tiếp quản có thể gây gián đoạn, chỉ cho phép một lần trên mỗi kết nối vật lý mới và giải thích trước về micro.

**Tách chính sách khỏi phiên thực tế.** Lưu lựa chọn theo địa chỉ tai nghe. Theo dõi riêng nguồn đang phát, lần kết nối vật lý, nguyên nhân dừng và đầu ra do app đã đổi. Chặn tự khởi động lại khi người dùng tắt, đổi đầu ra, chuyển sang điện thoại, thiết bị bận, mất quyền thu hoặc khi app đang trả tai nghe cho macOS. Không dùng sự kiện mở lại kênh điều khiển làm bằng chứng có phiên Bluetooth mới. Chỉ hiện LDAC khi cấu hình đã thương lượng là LDAC, phân biệt đang chờ âm thanh với đang truyền. Đây là đề xuất thay đổi chính sách ở [ADR 0001](adr/0001-use-a-core-audio-process-tap-for-ldac.md), chưa được triển khai.

| Tình huống cần thử trên WF-1000XM5 | Tiêu chí đạt |
|---|---|
| Mở app với tai nghe đang phát AAC, bật tai nghe sau khi mở app, ngắt/nối từ macOS | Phân biệt ba đường vào, không tự tạo vòng ngắt/nối, ghi thời gian đến gói âm thanh đầu tiên |
| Chuyển qua điện thoại, nhận cuộc gọi, Mac có thông báo rồi quay lại Mac | Không giành lại nguồn của điện thoại, không tự ghim Mac, khôi phục theo đúng lựa chọn |
| Họp bằng micro Mac rồi yêu cầu micro tai nghe | Có cách trả micro rõ ràng, đo thời gian Mac nhận lại micro |
| Chờ im lặng rồi phát tiếng báo ngắn, video, thoại | Đo phần âm đầu bị mất, độ trễ hình/tiếng và số lần tự phát lại ngoài ý muốn |
| Đổi sang HDMI, DAC, driver biến mất, thu bị từ chối, thoát hoặc sleep/wake | Tôn trọng đầu ra mới, không kẹt ở thiết bị ảo, kiểm tra rò âm ra loa |
| Nhạc 44,1/48/96 kHz, Adaptive và mức cố định, có/không multipoint, quét Bluetooth | Ghi codec đã chọn, bitrate thực tế, số lần khựng, thời gian phục hồi, CPU và mức hao pin |
