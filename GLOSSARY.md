# SonyBridge

SonyBridge quản lý cài đặt tai nghe Sony và lựa chọn nguồn phát khi dùng multipoint. Trên macOS, SonyBridge còn hỗ trợ phát âm thanh chất lượng cao (LDAC, aptX HD, aptX, AAC, SBC XQ) từ Mac tới tai nghe.

## Language

**Codec tai nghe báo về**

Tên codec mà SonyBridge đọc từ tai nghe qua kết nối điều khiển Sony RFCOMM.

**High-quality audio (Âm thanh Bluetooth chất lượng cao)**

Chế độ bật thủ công trên macOS để SonyBridge tự mở phiên A2DP phát LDAC / aptX HD / aptX / AAC / SBC XQ qua Core Audio process tap (hoặc qua `SonyBridgeAudio.driver` tùy chọn để lên 88.2 / 96 kHz).

**Phiên phát đang hoạt động**

Khoảng thời gian SonyBridge đã thương lượng xong codec và đang truyền gói âm thanh từ Mac tới tai nghe.
