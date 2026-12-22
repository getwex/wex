# Renders Wex's icons from the SVGs here into the asset catalog, every size: the Mac
# app icon (edge to edge; macOS rounds it), the icon as a picture inside the app, and
# the iPhone icon.
# Needs Playwright's Chromium (pip install playwright; playwright install chromium).
#   python3 macos/Icons/render.py
import asyncio, io, pathlib
from PIL import Image
from playwright.async_api import async_playwright

HERE = pathlib.Path(__file__).resolve().parent
ASSETS = HERE.parent / "Assets.xcassets"

async def render(svg: pathlib.Path) -> Image.Image:
    async with async_playwright() as p:
        browser = await p.chromium.launch()
        page = await browser.new_page(viewport={"width": 1024, "height": 1024})
        await page.set_content(f'<html><body style="margin:0;background:transparent">{svg.read_text()}</body></html>')
        png = await page.screenshot(omit_background=True, clip={"x": 0, "y": 0, "width": 1024, "height": 1024})
        await browser.close()
    return Image.open(io.BytesIO(png)).convert("RGBA")

def save(image: Image.Image, size: int, path: pathlib.Path, opaque=False):
    out = image.resize((size, size), Image.LANCZOS)
    if opaque:
        out = out.convert("RGB")
    out.save(path, optimize=True)

async def main():
    mac = await render(HERE / "wex-mac.svg")
    for base in (16, 32, 128, 256, 512):
        save(mac, base, ASSETS / f"LosttyMacIcon.appiconset/LosttyMacIcon-{base}x{base}.png")
        save(mac, base * 2, ASSETS / f"LosttyMacIcon.appiconset/LosttyMacIcon-{base}x{base}@2x.png")
    picture = await render(HERE / "wex-image.svg")
    for size in (256, 512, 1024):
        save(picture, size, ASSETS / f"LosttyIconImage.imageset/LosttyIconImage-{size}.png")
    phone = await render(HERE / "wex-phone.svg")
    save(phone, 1024, ASSETS / "LosttyPhoneIcon.appiconset/LosttyPhoneIcon-1024.png", opaque=True)

asyncio.run(main())
