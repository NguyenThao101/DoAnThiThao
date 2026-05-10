const puppeteer = require('puppeteer');
(async () => {
    try {
        const browser = await puppeteer.launch({ headless: true, args: ['--no-sandbox'] });
        const page = await browser.newPage();
        await page.goto('https://www.google.com/maps/search/quán+bún+cá', { waitUntil: 'networkidle2' });
        await new Promise(r => setTimeout(r, 6000));
        const res = await page.evaluate(() => {
            return Array.from(document.querySelectorAll('[role="article"], .Nv2PK')).slice(0,3).map(c => {
                const w4s = Array.from(c.querySelectorAll('.W4Efsd')).map(w => w.innerText);
                let aria = Array.from(c.querySelectorAll('[aria-label]')).map(x => x.getAttribute('aria-label'));
                return { text: c.innerText.replace(/\n/g, ' '), w4s, aria };
            });
        });
        console.log(JSON.stringify(res, null, 2));
        await browser.close();
    } catch(e) {
        console.error(e);
    }
})();