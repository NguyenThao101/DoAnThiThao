const puppeteer = require('puppeteer');
(async () => {
  const browser = await puppeteer.launch({ headless: true });
  const page = await browser.newPage();
  await page.goto('https://www.google.com/maps/search/quán+bún', { waitUntil: 'domcontentloaded' });
  await new Promise(r => setTimeout(r, 6000));
  const items = await page.evaluate(() => {
    return Array.from(document.querySelectorAll('[role=\"article\"], .Nv2PK')).slice(0,3).map(c => {
        let p = Array.from(c.querySelectorAll('[aria-label]')).map(x => x.getAttribute('aria-label'));
        return { text: c.innerText.substring(0, 100), aria: p.filter(a => a && a.includes('dánh giá')) };
    });
  });
  console.log(JSON.stringify(items, null, 2));
  await browser.close();
})();
