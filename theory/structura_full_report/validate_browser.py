from pathlib import Path
from playwright.sync_api import sync_playwright
import json
root=Path(__file__).parent
with sync_playwright() as p:
    browser=p.chromium.launch(headless=True,executable_path='/usr/bin/chromium',args=['--no-sandbox'])
    page=browser.new_page(viewport={'width':1536,'height':1050},device_scale_factor=1)
    errors=[]
    page.on('pageerror',lambda e:errors.append(str(e)))
    page.set_content((root/'structura_full_engine_report.html').read_text(),wait_until='load')
    page.screenshot(path=str(root/'overview_preview.png'))
    assert page.locator('.tech-card').count()==144
    assert page.locator('.source').count()==95
    page.locator('#tech-search').fill('T059')
    assert page.locator('.tech-card:visible').count()==1
    page.locator('#tech-T059').scroll_into_view_if_needed()
    page.locator('#tech-T059 summary').click()
    page.screenshot(path=str(root/'technique_preview.png'))
    page.locator('#tech-search').fill('')
    page.evaluate("location.hash='chapter-27'")
    page.wait_for_timeout(200)
    page.locator('#chapter-27').scroll_into_view_if_needed()
    page.screenshot(path=str(root/'roadmap_preview.png'))
    desktop_overflow=page.evaluate('document.documentElement.scrollWidth>innerWidth')
    page=browser.new_page(viewport={'width':390,'height':844},device_scale_factor=1)
    page.set_content((root/'structura_full_engine_report.html').read_text(),wait_until='load')
    mobile_overflow=page.evaluate('document.documentElement.scrollWidth>innerWidth')
    page.screenshot(path=str(root/'mobile_preview.png'))
    print(json.dumps(dict(page_errors=errors,desktop_overflow=desktop_overflow,mobile_overflow=mobile_overflow,cards=144,sources=95,filter='T059 => one visible card',browser='headless Chromium'),ensure_ascii=False,indent=2))
    assert not errors
    assert not desktop_overflow
    assert not mobile_overflow
    (root/'browser_validation.json').write_text(json.dumps(dict(page_errors=errors,desktop_overflow=desktop_overflow,mobile_overflow=mobile_overflow,cards=144,sources=95,filter='T059 => one visible card',browser='headless Chromium'),ensure_ascii=False,indent=2))
    browser.close()
