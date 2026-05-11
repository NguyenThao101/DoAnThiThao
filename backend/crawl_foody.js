require('dotenv').config();
const puppeteer = require('puppeteer');
const mysql = require('mysql2/promise');

// ===== CONFIG =====
const CONCURRENCY = 3;

// ===== DB =====
const db = mysql.createPool({
  host: process.env.DB_HOST || 'localhost',
  user: process.env.DB_USER || 'root',
  password: process.env.DB_PASS || process.env.DB_PASSWORD || '101203',
  database: process.env.DB_NAME || 'do_an',
  waitForConnections: true,
  connectionLimit: 10
});

const sleep = (ms) => new Promise(r => setTimeout(r, ms));

function normalizeFoodyQuery(query) {
  return String(query || '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/đ/g, 'd')
    .replace(/Đ/g, 'D')
    .replace(/\s+/g, ' ')
    .trim();
}

// ===== VALIDATE =====
function isValid(name, address) {
  if (!name || !address) return false;

  const lower = name.toLowerCase();
  const blacklist = ['foody', 'địa điểm'];

  if (
    name.length < 5 ||
    blacklist.some(w => lower.includes(w))
  ) return false;

  return true;
}

// ===== CHECK SOURCE EXISTS =====
async function sourceExists(url) {
  const [rows] = await db.execute(
    `SELECT 1 FROM restaurant_sources WHERE source_url=? LIMIT 1`,
    [url]
  );
  return rows.length > 0;
}

// ===== UPSERT =====
async function saveRestaurant(data, url) {
  if (!isValid(data.name, data.address)) return null;

  const [rows] = await db.execute(
    `SELECT id FROM restaurants WHERE name=? AND address=? LIMIT 1`,
    [data.name, data.address]
  );

  let id;

  if (rows.length) {
    id = rows[0].id;
  } else {
    const [res] = await db.execute(
      `INSERT INTO restaurants (name, address) VALUES (?, ?)`,
      [data.name, data.address]
    );
    id = res.insertId;
  }

  await db.execute(
    `INSERT INTO restaurant_sources
     (restaurant_id, source, source_url, rating, total_reviews)
     VALUES (?, 'foody', ?, ?, ?)
     ON DUPLICATE KEY UPDATE
       rating = VALUES(rating),
       total_reviews = VALUES(total_reviews)`,
    [id, url, data.rating, data.totalReviews]
  );

  return id;
}

// ===== SCROLL =====
async function scroll(page) {
  await page.evaluate(async () => {
    await new Promise(resolve => {
      let lastHeight = 0;

      const timer = setInterval(() => {
        window.scrollBy(0, 500);

        if (document.body.scrollHeight === lastHeight) {
          clearInterval(timer);
          resolve();
        }

        lastHeight = document.body.scrollHeight;
      }, 500);
    });
  });
}

// ===== GET LINKS =====
async function getLinks(page, query, limit) {
  const variants = [...new Set([String(query || '').trim(), normalizeFoodyQuery(query)].filter(Boolean))];
  const collected = [];

  for (const variant of variants) {
    const url = `https://www.foody.vn/ha-noi/dia-diem?q=${encodeURIComponent(variant)}&ss=header_search_form`;

    await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 30000 });
    await sleep(2500);
    await scroll(page);

    const links = await page.evaluate(() => {
      const anchors = document.querySelectorAll('a[href*="/ha-noi/"]');
      const result = [];

      anchors.forEach(a => {
        const href = (a.href || '').split('#')[0];
        if (!href) return;

        const lowered = href.toLowerCase();
        if (
          lowered.includes('/dia-diem') ||
          lowered.includes('/thuong-hieu') ||
          lowered.includes('/bo-suu-tap') ||
          lowered.includes('/hinh-anh') ||
          lowered.includes('/album') ||
          lowered.includes('/binh-luan') ||
          lowered.includes('/video') ||
          lowered.includes('/o-dau') ||
          lowered.includes('/coupon') ||
          lowered.includes('/khuyen-mai') ||
          lowered.includes('/su-kien') ||
          lowered.includes('/top-thanh-vien') ||
          lowered.includes('/khu-vuc') ||
          lowered.includes('shopeefood')
        ) {
          return;
        }

        if (
          /^https:\/\/www\.foody\.vn\/ha-noi\/[^\/?#]+$/i.test(href) ||
          /^https:\/\/www\.foody\.vn\/ha-noi\/[^\/?#]+\-\d+$/i.test(href)
        ) {
          result.push(href);
        }
      });

      return [...new Set(result)];
    });

    for (const link of links) {
      if (!collected.includes(link)) {
        collected.push(link);
      }
      if (collected.length >= limit) {
        return collected.slice(0, limit);
      }
    }
  }

  return collected.slice(0, limit);
}

// ===== CRAWL DETAIL =====
async function crawlDetail(page, url) {
  await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 30000 });
  await sleep(1500);

  try {
    await page.waitForSelector('h1, [itemprop="name"]', { timeout: 8000 });
  } catch {
    return null;
  }

  await scroll(page);

  return await page.evaluate(() => {
    const text = (sel) => document.querySelector(sel)?.innerText?.trim() || null;

    const name = text('h1') || text('[itemprop="name"]');

    const address =
      text('[class*="address"]') ||
      text('[itemprop="streetAddress"]') ||
      text('.res-common-add') ||
      text('.address');

    let rating = null;
    const r = text('[class*="point"], [class*="rating"], [itemprop="ratingValue"]');
    if (r) {
      const m = r.match(/\d+(\.\d+)?/);
      if (m) rating = parseFloat(m[0]);
    }

    let totalReviews = null;
    const rev = text('[class*="review"], [itemprop="ratingCount"]');
    if (rev) {
      const num = rev.replace(/[^\d]/g, '');
      if (num) totalReviews = parseInt(num);
    }

    // JSON-LD fallback used by many Foody pages.
    if (!rating || !totalReviews) {
      try {
        const scripts = Array.from(document.querySelectorAll('script[type="application/ld+json"]'));
        for (const s of scripts) {
          const raw = s.textContent || '';
          if (!raw.trim()) continue;
          const data = JSON.parse(raw);
          const list = Array.isArray(data) ? data : [data];
          for (const it of list) {
            const agg = it && it.aggregateRating;
            if (!rating && agg && agg.ratingValue) rating = Number(agg.ratingValue);
            if (!totalReviews && agg && (agg.ratingCount || agg.reviewCount)) {
              totalReviews = Number(agg.ratingCount || agg.reviewCount);
            }
          }
        }
      } catch (_) {}
    }

    return { name, address, rating, totalReviews };
  });
}

// ===== WORKER =====
async function worker(browser, links) {
  const page = await browser.newPage();

  for (const link of links) {
    try {
      const exists = await sourceExists(link);
      if (exists) {
        console.log('⏭ Skip:', link);
        continue;
      }

      const data = await crawlDetail(page, link);

      if (!data || !isValid(data.name, data.address)) {
        console.log('❌ Invalid:', link);
        continue;
      }

      await saveRestaurant(data, link);

      console.log('✅ Saved:', data.name);

      await sleep(1000);

    } catch (e) {
      console.log('🔥 ERROR:', link, e.message);
    }
  }

  await page.close();
}

async function runCrawl(queries = [], options = {}) {
  const headless = options.headless !== undefined
    ? options.headless
    : (process.env.PUPPETEER_HEADLESS !== 'false');
  const limit = options.limit || 10;
  const progress = [];

  const browser = await puppeteer.launch({
    headless,
    args: ['--no-sandbox', '--disable-setuid-sandbox']
  });

  try {
    const page = await browser.newPage();
    await page.setViewport({ width: 1280, height: 900 });
    await page.setUserAgent('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124 Safari/537.36');

    for (const query of queries) {
      const item = {
        query,
        source: 'foody',
        status: 'pending',
        saved: 0,
        skipped: 0,
        errors: [],
        results: [],
      };

      try {
        const links = await getLinks(page, String(query), limit);
        for (const link of links) {
          try {
            const exists = await sourceExists(link);
            if (exists && options.skipExisting !== false) {
              item.skipped += 1;
              continue;
            }

            const detailPage = await browser.newPage();
            await detailPage.setViewport({ width: 1280, height: 900 });
            await detailPage.setUserAgent('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124 Safari/537.36');

            const data = await crawlDetail(detailPage, link);
            await detailPage.close();

            if (!data || !isValid(data.name, data.address)) {
              item.errors.push(`Invalid data: ${link}`);
              continue;
            }

            item.results.push({
              ...data,
              href: link,
              source: 'foody',
            });

            if (!options.dryRun) {
              const id = await saveRestaurant(data, link);
              if (id) {
                item.saved += 1;
              } else {
                item.skipped += 1;
              }
            } else {
              item.saved += 1;
            }

            await sleep(600);
          } catch (err) {
            item.errors.push(err && err.message ? err.message : String(err));
          }
        }

        item.status = 'done';
      } catch (err) {
        item.status = 'error';
        item.errors.push(err && err.message ? err.message : String(err));
      }

      progress.push(item);
    }
  } finally {
    await browser.close();
  }

  return progress;
}

// ===== CLI =====
function arg(name) {
  const f = process.argv.find(a => a.startsWith(`--${name}=`));
  return f ? f.split('=')[1] : null;
}

// ===== MAIN =====
async function run() {
  const query = arg('query');
  const limit = parseInt(arg('limit')) || 10;

  if (!query) {
    console.log('❌ Missing --query');
    return;
  }

  const browser = await puppeteer.launch({
    headless: false,
    args: ['--no-sandbox']
  });

  const page = await browser.newPage();

  console.log('🔍 Crawling:', query);

  const links = await getLinks(page, query, limit);

  console.log(`📌 Found ${links.length} links`);

  // chia job
  const chunks = Array.from({ length: CONCURRENCY }, () => []);
  links.forEach((link, i) => {
    chunks[i % CONCURRENCY].push(link);
  });

  await Promise.all(chunks.map(c => worker(browser, c)));

  await browser.close();

  console.log('🎉 DONE');
}

if (require.main === module) {
  run().catch((e) => {
    console.error('🔥 FATAL:', e.message);
    process.exit(2);
  });
}

module.exports = { run, runCrawl, getLinks, crawlDetail, saveRestaurant, sourceExists };

