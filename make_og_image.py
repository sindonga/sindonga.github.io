#!/usr/bin/env python3
"""카톡 링크 미리보기 기본 이미지(1200x630) 생성 — og-image.png

관리자 화면의 '🖼️ 미리보기 이미지'에서 직접 올리기 전까지 쓰는 기본 이미지.
디자인: 브랜드 블루(#2563EB) 계열 그라데이션 + 신동아공인중개사사무소 / 계약 진행 일정 안내
"""
from PIL import Image, ImageDraw, ImageFont

W, H = 1200, 630
FONT = "/usr/share/fonts/pickle-hwp/NotoSansCJKkr-Regular.otf"

BLUE_L = (37, 99, 235)     # #2563EB
BLUE_D = (21, 43, 122)     # 진한 남색
WHITE = (255, 255, 255)


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def font(size):
    return ImageFont.truetype(FONT, size)


def text(d, xy, s, f, fill, bold=0, anchor=None):
    """한글 폰트가 Regular 하나뿐이라 굵기는 stroke_width 로 흉내."""
    if bold:
        d.text(xy, s, font=f, fill=fill, anchor=anchor, stroke_width=bold, stroke_fill=fill)
    else:
        d.text(xy, s, font=f, fill=fill, anchor=anchor)


def main(out="og-image.png"):
    img = Image.new("RGB", (W, H), BLUE_D)
    d = ImageDraw.Draw(img, "RGBA")

    # 1) 대각선 그라데이션 배경
    for y in range(H):
        for_x = y / (H - 1)
        d.line([(0, y), (W, y)], fill=lerp(BLUE_D, BLUE_L, for_x * 0.9))

    # 2) 오른쪽 위 밝은 원(부드러운 빛)
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([W - 520, -260, W + 220, 420], fill=(255, 255, 255, 34))
    gd.ellipse([W - 380, 40, W + 60, 470], fill=(255, 255, 255, 20))
    img = Image.alpha_composite(img.convert("RGBA"), glow).convert("RGB")
    d = ImageDraw.Draw(img, "RGBA")

    # 3) 왼쪽 아래 옅은 사선 무늬(너무 티나지 않게)
    for i in range(-2, 14):
        x0 = i * 120
        d.line([(x0, H), (x0 + 420, H - 420)], fill=(255, 255, 255, 10), width=26)

    # 4) 오른쪽 계약 문서 카드(도형)
    cx, cy, cw, ch = 792, 158, 300, 380
    d.rounded_rectangle([cx + 10, cy + 14, cx + cw + 10, cy + ch + 14], radius=26,
                        fill=(6, 18, 52, 90))                      # 그림자
    d.rounded_rectangle([cx, cy, cx + cw, cy + ch], radius=26,
                        fill=(255, 255, 255, 245))
    # 문서 상단 파란 헤더 띠
    d.rounded_rectangle([cx, cy, cx + cw, cy + 78], radius=26, fill=BLUE_L)
    d.rectangle([cx, cy + 52, cx + cw, cy + 78], fill=BLUE_L)
    # 체크 표시 3줄 (일정 · 준비물 · 확인)
    rows = [(cx + 34, cy + 122), (cx + 34, cy + 196), (cx + 34, cy + 270)]
    for i, (rx, ry) in enumerate(rows):
        done = i < 2
        d.ellipse([rx, ry, rx + 34, ry + 34], fill=(37, 99, 235) if done else (226, 232, 240))
        if done:
            pts = [(rx + 9, ry + 18), (rx + 15, ry + 24), (rx + 26, ry + 11)]
            d.line(pts, fill=WHITE, width=4, joint="curve")
        bw = [176, 150, 132][i]
        d.rounded_rectangle([rx + 50, ry + 8, rx + 50 + bw, ry + 26], radius=9,
                            fill=(203, 213, 225) if not done else (226, 232, 240))
    # 아래쪽 서명 줄
    d.rounded_rectangle([cx + 34, cy + ch - 62, cx + cw - 34, cy + ch - 44], radius=9,
                        fill=(219, 234, 254))

    # 5) 왼쪽 텍스트 블록
    x = 92
    # 배지
    badge = "부동산 계약 안내"
    bf = font(26)
    tw = d.textlength(badge, font=bf)
    d.rounded_rectangle([x, 132, x + tw + 40, 184], radius=26, fill=(255, 255, 255, 46))
    text(d, (x + 20, 146), badge, bf, (231, 240, 255))

    # 제목
    text(d, (x - 2, 208), "계약 진행 일정 안내", font(76), WHITE, bold=1)

    # 상호
    text(d, (x, 322), "신동아공인중개사사무소", font(40), (219, 234, 254), bold=1)

    # 구분선
    d.rounded_rectangle([x, 396, x + 104, 402], radius=3, fill=(147, 180, 253))

    # 설명
    text(d, (x, 430), "계약 일정과 챙길 것을 한 번에 확인하세요", font(29), (199, 216, 250))

    # 하단 전화
    text(d, (x, 508), "031-388-7788", font(30), WHITE, bold=1)
    text(d, (x + 218, 512), "· 진행 상황은 링크에서 바로 반영됩니다", font(24), (170, 195, 240))

    img.save(out, "PNG", optimize=True)
    print("saved", out, img.size)


if __name__ == "__main__":
    main()
