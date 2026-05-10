const puppeteer = require('puppeteer');
(async () => {
    try {
        const browser = await puppeteer.launch({ headless: true, args: ['--no-sandbox'] });
        const page = await browser.newPage();
        await page.goto('https://www.google.com/maps/search/quán+bún+cá', { waitUntil: 'networkidle2' });
        await new Promise(r => setTimeout(r, 6000));
        const res = await page.evaluate(() => {
            return Array.from(document.querySelectorAll('[role="article"], .Nv2PK')).slice(0,3).map(c => {
                let els = Array.from(c.querySelectorAll('[aria-label]')).map(x => x.getAttribute('aria-label'));
                return els.filter(x => x && (x.includes('đánh giá') || x.includes('review')));
            });
        });
        console.log(JSON.stringify(res, null, 2));
        await browser.close();
    } catch(e) {
        console.error(e);
    }
})();