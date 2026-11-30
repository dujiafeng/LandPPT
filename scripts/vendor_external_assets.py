"""
下载项目中所有外部 CDN 静态资源到 src/landppt/web/static/vendor/，
并自动将源代码中的 CDN URL 替换为本地 /static/vendor/ 路径。

用法:
    python scripts/vendor_external_assets.py            # 下载并替换
    python scripts/vendor_external_assets.py --download-only   # 只下载不替换
    python scripts/vendor_external_assets.py --list            # 只列出资源不下载

可重复执行：已存在的文件会跳过下载，已替换的 URL 不会再次替换。
"""
import sys
import json
import ssl
import urllib.request
import urllib.error
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor, as_completed

PROJECT_ROOT = Path(__file__).resolve().parent.parent
VENDOR_DIR = PROJECT_ROOT / "src" / "landppt" / "web" / "static" / "vendor"

# ============================================================================
# 资源清单: (CDN URL, 本地相对路径)
# 路径规划: 镜像 cdn 的目录结构便于版本管理
# ============================================================================
RESOURCES = [
    # ---- Chart.js (用于 PPT 模板) ----
    ("https://cdn.bootcdn.net/ajax/libs/Chart.js/4.4.1/chart.umd.js",
     "chart.js/4.4.1/chart.umd.js"),

    # ---- ECharts (用于 PPT 模板) ----
    ("https://cdn.bootcdn.net/ajax/libs/echarts/5.5.0/echarts.min.js",
     "echarts/5.5.0/echarts.min.js"),

    # ---- Font Awesome 6.5.1 (PPT 模板使用) ----
    ("https://cdn.bootcdn.net/ajax/libs/font-awesome/6.5.1/css/all.min.css",
     "font-awesome/6.5.1/css/all.min.css"),
    # webfonts (Font Awesome CSS 通过 ../webfonts/ 引用)
    ("https://cdn.bootcdn.net/ajax/libs/font-awesome/6.5.1/webfonts/fa-solid-900.woff2",
     "font-awesome/6.5.1/webfonts/fa-solid-900.woff2"),
    ("https://cdn.bootcdn.net/ajax/libs/font-awesome/6.5.1/webfonts/fa-solid-900.ttf",
     "font-awesome/6.5.1/webfonts/fa-solid-900.ttf"),
    ("https://cdn.bootcdn.net/ajax/libs/font-awesome/6.5.1/webfonts/fa-regular-400.woff2",
     "font-awesome/6.5.1/webfonts/fa-regular-400.woff2"),
    ("https://cdn.bootcdn.net/ajax/libs/font-awesome/6.5.1/webfonts/fa-regular-400.ttf",
     "font-awesome/6.5.1/webfonts/fa-regular-400.ttf"),
    ("https://cdn.bootcdn.net/ajax/libs/font-awesome/6.5.1/webfonts/fa-brands-400.woff2",
     "font-awesome/6.5.1/webfonts/fa-brands-400.woff2"),
    ("https://cdn.bootcdn.net/ajax/libs/font-awesome/6.5.1/webfonts/fa-brands-400.ttf",
     "font-awesome/6.5.1/webfonts/fa-brands-400.ttf"),
    ("https://cdn.bootcdn.net/ajax/libs/font-awesome/6.5.1/webfonts/fa-v4compatibility.woff2",
     "font-awesome/6.5.1/webfonts/fa-v4compatibility.woff2"),
    ("https://cdn.bootcdn.net/ajax/libs/font-awesome/6.5.1/webfonts/fa-v4compatibility.ttf",
     "font-awesome/6.5.1/webfonts/fa-v4compatibility.ttf"),

    # ---- Font Awesome 6.0.0 (Web UI 模板使用) ----
    ("https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.0.0/css/all.min.css",
     "font-awesome/6.0.0/css/all.min.css"),
    ("https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.0.0/webfonts/fa-solid-900.woff2",
     "font-awesome/6.0.0/webfonts/fa-solid-900.woff2"),
    ("https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.0.0/webfonts/fa-solid-900.ttf",
     "font-awesome/6.0.0/webfonts/fa-solid-900.ttf"),
    ("https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.0.0/webfonts/fa-regular-400.woff2",
     "font-awesome/6.0.0/webfonts/fa-regular-400.woff2"),
    ("https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.0.0/webfonts/fa-regular-400.ttf",
     "font-awesome/6.0.0/webfonts/fa-regular-400.ttf"),
    ("https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.0.0/webfonts/fa-brands-400.woff2",
     "font-awesome/6.0.0/webfonts/fa-brands-400.woff2"),
    ("https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.0.0/webfonts/fa-brands-400.ttf",
     "font-awesome/6.0.0/webfonts/fa-brands-400.ttf"),
    ("https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.0.0/webfonts/fa-v4compatibility.woff2",
     "font-awesome/6.0.0/webfonts/fa-v4compatibility.woff2"),
    ("https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.0.0/webfonts/fa-v4compatibility.ttf",
     "font-awesome/6.0.0/webfonts/fa-v4compatibility.ttf"),

    # ---- Bootstrap 5.1.3 ----
    ("https://cdn.jsdelivr.net/npm/bootstrap@5.1.3/dist/css/bootstrap.min.css",
     "bootstrap/5.1.3/css/bootstrap.min.css"),
    ("https://cdn.jsdelivr.net/npm/bootstrap@5.1.3/dist/js/bootstrap.bundle.min.js",
     "bootstrap/5.1.3/js/bootstrap.bundle.min.js"),

    # ---- CodeMirror 5.65.2 ----
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/codemirror.min.css",
     "codemirror/5.65.2/codemirror.min.css"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/codemirror.min.js",
     "codemirror/5.65.2/codemirror.min.js"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/theme/monokai.min.css",
     "codemirror/5.65.2/theme/monokai.min.css"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/theme/material.min.css",
     "codemirror/5.65.2/theme/material.min.css"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/theme/dracula.min.css",
     "codemirror/5.65.2/theme/dracula.min.css"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/addon/dialog/dialog.min.css",
     "codemirror/5.65.2/addon/dialog/dialog.min.css"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/addon/dialog/dialog.min.js",
     "codemirror/5.65.2/addon/dialog/dialog.min.js"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/addon/edit/closebrackets.min.js",
     "codemirror/5.65.2/addon/edit/closebrackets.min.js"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/addon/edit/closetag.min.js",
     "codemirror/5.65.2/addon/edit/closetag.min.js"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/addon/edit/matchtags.min.js",
     "codemirror/5.65.2/addon/edit/matchtags.min.js"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/addon/fold/foldcode.min.js",
     "codemirror/5.65.2/addon/fold/foldcode.min.js"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/addon/fold/foldgutter.min.js",
     "codemirror/5.65.2/addon/fold/foldgutter.min.js"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/addon/fold/xml-fold.min.js",
     "codemirror/5.65.2/addon/fold/xml-fold.min.js"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/addon/search/search.min.js",
     "codemirror/5.65.2/addon/search/search.min.js"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/addon/search/searchcursor.min.js",
     "codemirror/5.65.2/addon/search/searchcursor.min.js"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/mode/css/css.min.js",
     "codemirror/5.65.2/mode/css/css.min.js"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/mode/htmlmixed/htmlmixed.min.js",
     "codemirror/5.65.2/mode/htmlmixed/htmlmixed.min.js"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/mode/javascript/javascript.min.js",
     "codemirror/5.65.2/mode/javascript/javascript.min.js"),
    ("https://cdnjs.cloudflare.com/ajax/libs/codemirror/5.65.2/mode/xml/xml.min.js",
     "codemirror/5.65.2/mode/xml/xml.min.js"),

    # ---- D3.js 7.9.0 ----
    ("https://cdnjs.cloudflare.com/ajax/libs/d3/7.9.0/d3.min.js",
     "d3/7.9.0/d3.min.js"),
]

LOCAL_BASE = "/static/vendor/"

# 需要替换引用的目标文件类型
TARGET_FILE_GLOBS = [
    "template_examples/*.json",
    "src/landppt/web/templates/**/*.html",
    "src/landppt/web/static/js/**/*.js",
]


def download_one(url: str, rel_path: str) -> tuple[str, str, bool, str]:
    """下载单个资源；返回 (url, rel_path, success, message)"""
    target = VENDOR_DIR / rel_path
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists() and target.stat().st_size > 0:
        return url, rel_path, True, f"已存在 ({target.stat().st_size} bytes)"

    try:
        ctx = ssl.create_default_context()
        req = urllib.request.Request(url, headers={
            "User-Agent": "Mozilla/5.0 (compatible; LandPPT-AssetFetcher/1.0)"
        })
        with urllib.request.urlopen(req, timeout=60, context=ctx) as resp:
            data = resp.read()
        target.write_bytes(data)
        return url, rel_path, True, f"下载成功 ({len(data)} bytes)"
    except urllib.error.URLError as e:
        return url, rel_path, False, f"网络错误: {e}"
    except Exception as e:
        return url, rel_path, False, f"失败: {e}"


def do_download() -> list[tuple[str, str, bool, str]]:
    """并行下载所有资源"""
    print(f"输出目录: {VENDOR_DIR}")
    print(f"待下载: {len(RESOURCES)} 个文件")
    print("-" * 60)

    results = []
    with ThreadPoolExecutor(max_workers=8) as pool:
        futures = {pool.submit(download_one, url, path): (url, path)
                   for url, path in RESOURCES}
        for fut in as_completed(futures):
            url, path, ok, msg = fut.result()
            status = "OK " if ok else "ERR"
            print(f"  [{status}] {path:60s} {msg}")
            results.append((url, path, ok, msg))
    return results


def do_replace() -> int:
    """将所有 CDN URL 替换为本地 /static/vendor/ 路径"""
    # 构造替换映射
    url_map = {url: LOCAL_BASE + path for url, path in RESOURCES}

    total_replacements = 0
    affected_files: list[Path] = []

    for glob_pattern in TARGET_FILE_GLOBS:
        for filepath in PROJECT_ROOT.glob(glob_pattern):
            if not filepath.is_file():
                continue
            try:
                content = filepath.read_text(encoding="utf-8")
            except Exception:
                continue

            original = content
            file_count = 0
            for cdn_url, local_url in url_map.items():
                if cdn_url in content:
                    cnt = content.count(cdn_url)
                    content = content.replace(cdn_url, local_url)
                    file_count += cnt

            if content != original:
                filepath.write_text(content, encoding="utf-8")
                total_replacements += file_count
                affected_files.append(filepath)
                rel = filepath.relative_to(PROJECT_ROOT)
                print(f"  替换 {file_count:3d} 处 -> {rel}")

    print()
    print(f"共修改 {len(affected_files)} 个文件，替换 {total_replacements} 处引用")
    return total_replacements


def main():
    args = sys.argv[1:]
    if "--list" in args:
        print(f"将下载 {len(RESOURCES)} 个资源到 {VENDOR_DIR}:")
        for url, path in RESOURCES:
            print(f"  {url}")
            print(f"    -> vendor/{path}")
        return

    if "--replace-only" not in args:
        print("=" * 60)
        print(" 第 1 步: 下载 CDN 资源")
        print("=" * 60)
        results = do_download()
        failed = [r for r in results if not r[2]]
        if failed:
            print()
            print(f"警告: {len(failed)} 个资源下载失败:")
            for url, path, _, msg in failed:
                print(f"  {url}: {msg}")
            if "--strict" in args:
                sys.exit(1)

    if "--download-only" in args:
        print()
        print("仅下载模式，跳过 URL 替换")
        return

    print()
    print("=" * 60)
    print(" 第 2 步: 替换源代码中的 CDN 引用")
    print("=" * 60)
    do_replace()
    print()
    print("完成! 现在可以运行 docker build 打包镜像，无需访问外部 CDN。")


if __name__ == "__main__":
    main()
