"""扫描项目中所有外部 CDN 静态资源引用"""
import json
import re
import os
import glob
from pathlib import Path

# 匹配 CDN 链接的正则
pattern = re.compile(
    r"https?://"
    r"(?:cdn\.bootcdn\.net|cdnjs\.cloudflare\.com|unpkg\.com|cdn\.jsdelivr\.net|"
    r"fonts\.googleapis\.com|fonts\.gstatic\.com|registry\.npmjs\.org)"
    r"[^\s\"'<>\\]+"
)

def clean_url(u: str) -> str:
    """去掉 URL 末尾的转义字符或符号"""
    return u.rstrip("\\").rstrip("/").rstrip("\\\\")

urls = set()
roots = [
    "template_examples/*.json",
    "src/landppt/web/templates/**/*.html",
    "src/landppt/web/static/**/*.js",
    "src/landppt/**/*.py",
    "frontend/src/**/*",
]

for root in roots:
    recursive = "**" in root
    glob_pattern = root
    for filepath in glob.glob(glob_pattern, recursive=recursive):
        if not os.path.isfile(filepath):
            continue
        try:
            with open(filepath, "r", encoding="utf-8") as fp:
                content = fp.read()
        except Exception:
            continue
        for m in pattern.finditer(content):
            u = clean_url(m.group())
            urls.add((u, filepath))

print(f"共发现 {len(set(u for u, _ in urls))} 个唯一 CDN URL:")
print()
for url in sorted(set(u for u, _ in urls)):
    files = sorted({f for u, f in urls if u == url})
    print(f"  {url}")
    for f in files:
        print(f"     <- {f}")
