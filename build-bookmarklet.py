#!/usr/bin/env python3
"""maemul-bookmarklet.src.js -> index.html 의 #mmBm href 값을 다시 채운다.
사용: python3 build-bookmarklet.py   (index.html 을 제자리에서 고친다)
"""
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SRC = HERE / "maemul-bookmarklet.src.js"
HTML = HERE / "index.html"


def build() -> str:
    text = SRC.read_text(encoding="utf-8")
    idx = text.index("javascript:")
    code = " ".join(line.strip() for line in text[idx:].splitlines() if line.strip())
    # HTML 속성값 안에서 안전하도록 & 와 큰따옴표를 이스케이프한다.
    # (& 먼저, 그다음 ") 브라우저는 속성값의 문자 참조를 다시 풀어 주므로 실행되는 코드는 그대로다.
    return code.replace("&", "&amp;").replace('"', "&quot;")


def main() -> int:
    code = build()
    html = HTML.read_text(encoding="utf-8")
    pattern = re.compile(r'(<a [^>]*id="mmBm"[^>]*href=").*?(" draggable=)', re.DOTALL)
    if not pattern.search(html):
        print("mmBm 앵커를 찾지 못했습니다.", file=sys.stderr)
        return 1
    html2 = pattern.sub(lambda m: m.group(1) + code + m.group(2), html, count=1)
    if html2 == html:
        print("변경 없음")
        return 0
    HTML.write_text(html2, encoding="utf-8")
    print("mmBm href 갱신 완료 (%d자)" % len(code))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
