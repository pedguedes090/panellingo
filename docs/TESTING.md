# Test sites — where to point the extension

Danh sách mục tiêu để test tay, kèm những gì mỗi site làm khó renderer. Cập nhật lần cuối: đo từ
chính máy này bằng `curl` (xem `scripts/probe_sites.py`).

## Danh sách

| Site | Loại / ngôn ngữ | Tới được từ máy này | Render | Điều cần kiểm |
|---|---|---|---|---|
| https://www.baozimh.com/ | manhua giản thể (ZH) | **403** với curl — Cloudflare/WAF chặn client lạ, phải mở bằng Chrome thật | ảnh `<img>` + lazy, trang đọc dạng danh sách dọc | bubble dày, nhiều khung sát nhau, thỉnh thoảng chữ dọc |
| https://www.mh03.com/ | manhua (ZH) | **200**, HTML 54 KB | Next.js (React), `<img data-src>` lazy, không canvas | bubble nhỏ, chữ dọc, ảnh dài; phải cuộn cho ảnh load rồi mới kéo chọn |
| https://www.webtoons.com/en/ | webtoon / manhwa (EN) | **TLS bị reset** (DNS ra 203.104.174.129) → cần VPN/proxy trong browser | long-strip `<img>`, viewer cuộn dọc, nền tối | chữ ngang trên nền đen: kiểm palette mode + overlay khi cuộn rất xa |
| *manga — chọn đại* | manga (JA) | tuỳ site; `mangadex.org` cũng bị reset TLS từ máy này | thường là `<img>` từng trang, vừa màn hình | đây là case chuẩn nhất: 1 trang = 1 ảnh, 3–6 bubble, chữ dọc kiểu tategaki |

Ghi chú: 403/000 ở trên là của **curl**, không phải của Chrome. Trình duyệt thật có cookie, UA và
TLS đầy đủ nên baozimh vẫn mở bình thường; webtoons thì bị chặn ở tầng mạng nên cần VPN.

## Quy trình test tay (làm cho từng site)

1. Mở một chapter, cuộn tới trang có ≥ 3 bubble.
2. Click icon → kéo một bubble → box phải khớp đúng vị trí, chữ vừa trong bubble, không tràn.
3. Kéo lại đúng bubble đó → phải trả về tức thì từ memory (viền xanh, không có request OCR).
4. Cuộn xuống rồi cuộn lại → box vẫn dính đúng chữ (overlay dùng toạ độ trang, không phải viewport).
5. Double-click một box → sửa → Enter → reload trang, kéo lại → bản sửa tay còn nguyên (`confirmed`).
6. Thêm tên nhân vật vào glossary (options page) → kéo bubble có tên đó → kiểm thuật ngữ đúng.
7. Bubble chữ dọc (manhua/manhwa Nhật) → box phải nới rộng, chữ ngang vẫn đọc được.
8. Nền tối (webtoon) → bật palette mode trong options → kiểm tương phản chữ/nền.
9. Esc → mọi box biến mất, toolbar biến mất; click icon lại → chọn tiếp được, box cũ không sống lại.

## Bẫy đã biết

- **Quyền capture**: `captureVisibleTab` cần `activeTab`, chỉ có sau khi bạn click icon trên tab đó.
  Mở tab mới rồi bấm icon là đủ; nếu vừa reload trang thì click icon lại.
- **Ảnh lazy**: mh03 và baozimh chỉ load ảnh khi cuộn tới. Kéo chọn trên vùng trắng sẽ nhận
  `no text found` — cuộn cho ảnh hiện rồi hãy chọn.
- **SPA điều hướng nội bộ**: content script vẫn sống; full reload thì phải click icon lại.
- **Canvas-render**: nếu site vẽ trang vào `<canvas>`, mọi thứ vẫn chạy vì ta chụp frame đã render,
  không đọc DOM.
- **Chữ quá nhỏ**: box nhỏ hơn ~40×20 px thì chữ xuống 9 px; kéo rộng hơn một chút quanh bubble sẽ
  dễ đọc hơn (Lens vẫn trả đúng box bên trong).
- **Phạm vi**: chỉ dùng cho trang bạn có quyền đọc; extension không chạm DRM và không phát hành lại
  nội dung.

## Kiểm nhanh trước khi test tay

```bash
python scripts/probe_sites.py          # đọc URL trong file này, in status/title/img/canvas
python scripts/probe_sites.py --urls https://www.mh03.com/
```

Nếu một site trả `000` kèm `Recv failure` thì là chặn mạng/TLS, không phải site hỏng — bật VPN rồi thử
lại. `403` là WAF chặn curl, Chrome vẫn vào được.
