require('dotenv').config();
const puppeteer = require('puppeteer');
const mysql = require('mysql2/promise');
let minimist;
try { minimist = require('minimist'); } catch (e) { minimist = null; }
const DB_CFG = {
  host: process.env.DB_HOST || 'localhost',
  user: process.env.DB_USER || 'root',
  password: process.env.DB_PASS || '101203',
  database: process.env.DB_NAME || 'do_an'
};
const db = mysql.createPool(DB_CFG);
function sleep(ms) { return new Promise(resolve => setTimeout(resolve, ms)); }

async function existsGoogleSourceUrl(sourceUrl) {
  if (!sourceUrl) return false;
  const [rows] = await db.execute(
    'SELECT 1 FROM restaurant_sources WHERE source = ? AND source_url = ? LIMIT 1',
    ['google', sourceUrl]
  );
  return !!(rows && rows.length > 0);
}

async function existsRestaurantByNameAddress(name, address) {
  if (!name) return false;
  const [rows] = await db.execute(
    'SELECT 1 FROM restaurants WHERE name = ? AND address = ? LIMIT 1',
    [name, address || '']
  );
  return !!(rows && rows.length > 0);
}

async function upsertRestaurant(name, address, lat, lng, rating, totalReviews, openTime, closeTime, source_url, sourceName = 'google') {
  if (!name) return null;
  // Try to find existing
  let id = null;
  const [rows] = await db.execute('SELECT id FROM restaurants WHERE name = ? AND address = ? LIMIT 1', [name, address || '']);

  let googleMapUrl = sourceName === 'google' ? source_url : null;

  if (rows && rows.length > 0) {
    id = rows[0].id;
    if (googleMapUrl) {
      await db.execute(
        'UPDATE restaurants SET latitude = ?, longitude = ?, google_map_url = ? WHERE id = ?',
        [lat || null, lng || null, googleMapUrl, id]
      );
    } else {
      await db.execute(
        'UPDATE restaurants SET latitude = ?, longitude = ? WHERE id = ?',
        [lat || null, lng || null, id]
      );
    }
  } else {
    const [res] = await db.execute(
      'INSERT INTO restaurants (name, address, latitude, longitude, google_map_url) VALUES (?, ?, ?, ?, ?)',
      [name, address || '', lat || null, lng || null, googleMapUrl || null]
    );
    id = res.insertId;
  }

  // Update or insert restaurant_source
  const [srcRows] = await db.execute('SELECT id FROM restaurant_sources WHERE restaurant_id = ? AND source = ? LIMIT 1', [id, sourceName]);
  if (srcRows && srcRows.length > 0) {
    await db.execute(
      'UPDATE restaurant_sources SET source_url = ?, rating = ?, total_reviews = ?, opening_time = ?, closing_time = ? WHERE id = ?',
      [source_url || '', rating || null, totalReviews || null, openTime || null, closeTime || null, srcRows[0].id]
    );
  } else {
    await db.execute(
      'INSERT INTO restaurant_sources (restaurant_id, source, source_url, rating, total_reviews, opening_time, closing_time) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [id, sourceName, source_url || '', rating || null, totalReviews || null, openTime || null, closeTime || null]
    );
  }

  return id;
}
async function runCrawl(queries = [], options = {}) {
  const headless = options.headless !== undefined ? options.headless : (process.env.PUPPETEER_HEADLESS !== 'false');
  const limit = options.limit || 10;
  const skipExisting = options.skipExisting !== false;
  const browser = await puppeteer.launch({ headless: headless, args: ['--no-sandbox', '--disable-setuid-sandbox'] });
  const page = await browser.newPage();
  await page.setViewport({ width: 1280, height: 900 });
  await page.setUserAgent('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/110 Safari/537.36');
  const progress = [];
  for (const qObj of queries) {
    let qStr = qObj;
    let lat = null, lng = null, zoom = '17z';

    // Parse special grid format: "query|@lat,lng,zoom"
    if (typeof qStr === 'string' && qStr.includes('|@')) {
        const parts = qStr.split('|@');
        qStr = parts[0];
        const coords = parts[1].split(',');
        if (coords.length >= 2) {
            lat = coords[0];
            lng = coords[1];
            if (coords.length >= 3) zoom = coords[2];
        }
    }

    const item = { query: qObj, status: 'pending', saved: 0, skipped: 0, errors: [], results: [] };
    try {
      let searchUrl = 'https://www.google.com/maps/search/' + encodeURIComponent(qStr);
      if (lat && lng) {
          searchUrl += `/@${lat},${lng},${zoom}`;
      }

      await page.goto(searchUrl, { waitUntil: 'domcontentloaded', timeout: 30000 });
      await sleep(4000); // Wait for results to load

      // Auto scroll the list a few times to load more places in this grid
      await page.evaluate(async () => {
         const scrollable = document.querySelector('div[role="feed"]');
         if (scrollable) {
             for (let i = 0; i < 5; i++) {
                 scrollable.scrollTop = scrollable.scrollHeight;
                 await new Promise(r => setTimeout(r, 1000));
             }
         }
      });
      await sleep(2000);

      const resultItems = await page.evaluate((max) => {
        const items = [];
        const containers = Array.from(document.querySelectorAll('[role="article"], .Nv2PK, [data-result-id], .TFQHme'));
        for (const c of containers) {
          if (items.length >= max) break;
          try {
            const anchor = c.querySelector('a[href*="/maps/place/"], a[href*="/place/"]');
            const href = anchor ? anchor.href : null;
            // Name
            const nameEl = c.querySelector('.qBF1Pd') || c.querySelector('h3') || c.querySelector('.dbg0pd') || c.querySelector('[role="heading"]');
            const name = nameEl ? nameEl.innerText.trim() : null;
            // Address usually in W4Efsd
            let address = null;
            let openTime = null;
            let closeTime = null;

            const w4s = c.querySelectorAll('.W4Efsd');
            for (const w of w4s) {
                const text = w.innerText;
                const lower = text.toLowerCase();

                if (text && text.includes('·') && !text.includes('(') && !lower.includes('mở') && !lower.includes('đóng') && !lower.includes('close') && !lower.includes('open')) {
                    const parts = text.split('·');
                    if (parts.length > 1) {
                        address = parts.slice(1).join('·').trim();
                    }
                }

                if (lower.includes('mở cửa lúc') || lower.includes('opens')) {
                    const m = text.match(/(?:mở cửa lúc|Opens)\s+([\d:h\s]+(?:AM|PM|am|pm|sáng|chiều|tối)?)/i);
                    if (m) openTime = m[1].trim();
                }

                if (lower.includes('đóng cửa lúc') || lower.includes('closes')) {
                    const m = text.match(/(?:đóng cửa lúc|Closes)\s+([\d:h\s]+(?:AM|PM|am|pm|sáng|chiều|tối)?)/i);
                    if (m) closeTime = m[1].trim();
                }
            }
            if(!address){
                const addressEl = c.querySelector('.Io6YTe, .ZkP5Je');
                if(addressEl) address = addressEl.innerText.trim();
            }
            // Rating & Reviews
            let rating = null;
            let totalReviews = null;
            const text = c.innerText || '';
            const ratingAndReviewMatch = text.match(/([0-9][.,][0-9])[\s\n]*\([\s\n]*([\d.,\s]+)[\s\n]*\)/);
            if (ratingAndReviewMatch) {
                rating = parseFloat(ratingAndReviewMatch[1].replace(',', '.'));
                totalReviews = parseInt(ratingAndReviewMatch[2].replace(/[\s.,]/g, ''));
            } else {
                const ratingMatch = text.match(/([0-9][.,][0-9])/);
                if (ratingMatch) rating = parseFloat(ratingMatch[1].replace(',', '.'));
                else {
                    const starEl = c.querySelector('.MW4etd');
                    if(starEl) rating = parseFloat(starEl.innerText.replace(',', '.'));
                }
            }

            const reviewEls = c.querySelectorAll('[aria-label]');
            for (const rel of reviewEls) {
                const aria = rel.getAttribute('aria-label');
                if (aria && (aria.includes('đánh giá') || aria.includes('review'))) {
                    const m = aria.match(/([\d.,\s]+)\s*(?:bài\s+đánh\s+giá|đánh\s+giá|reviews)/i);
                    if (m) {
                        totalReviews = parseInt(m[1].replace(/[\s.,]/g, ''));
                        break;
                    }
                }
            }

            if (!totalReviews) {
                const reviewsMatch = text.match(/\(([\d.,\s]+)\)/);
                if (reviewsMatch) totalReviews = parseInt(reviewsMatch[1].replace(/[\s.,]/g, ''));
                else {
                  const revEl = c.querySelector('.UY7F9, span[aria-label*="đánh giá"]');
                  if(revEl) {
                     const m = revEl.innerText.match(/([\d.,\s]+)/);
                     if (m) totalReviews = parseInt(m[1].replace(/[\s.,]/g, ''));
                  }
                }
            }

            let lat = null, lng = null;
            if (href) {
                const m = href.match(/!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)/);
                if (m) { lat = parseFloat(m[1]); lng = parseFloat(m[2]); }
            }
            if (name) items.push({ name, address, rating, totalReviews, lat, lng, openTime, closeTime, href });
          } catch (e) { }
        }
        return items;
      }, limit);
      for (const extracted of resultItems) {
        if (!extracted.name) continue;
        item.results.push(extracted);
        console.log('Extracted ->', extracted);

        if (skipExisting && !options.dryRun) {
          const alreadyExistsBySource = await existsGoogleSourceUrl(extracted.href);
          const alreadyExistsByNameAddress = await existsRestaurantByNameAddress(extracted.name, extracted.address);
          if (alreadyExistsBySource || alreadyExistsByNameAddress) {
            item.skipped += 1;
            continue;
          }
        }

        if (!options.dryRun) {
           const restId = await upsertRestaurant(
               extracted.name, extracted.address, extracted.lat, extracted.lng, 
               extracted.rating, extracted.totalReviews, extracted.openTime, extracted.closeTime,
               extracted.href
           );
           if(restId) {
             item.saved += 1;

             // Now go to the detail page to crawl reviews
             if (extracted.href) {
                 try {
                     const detailPage = await browser.newPage();
                     await detailPage.setViewport({ width: 1280, height: 900 });
                     await detailPage.setUserAgent('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/110 Safari/537.36');

                     // Force Vietnamese language to get reviews in Vietnamese
                     let urlVi = extracted.href;
                     if (urlVi.includes('hl=')) {
                        urlVi = urlVi.replace(/hl=[a-zA-Z-]+/, 'hl=vi');
                     } else {
                        urlVi += (urlVi.includes('?') ? '&' : '?') + 'hl=vi';
                     }

                     await detailPage.goto(urlVi, { waitUntil: 'domcontentloaded', timeout: 30000 });
                     await sleep(4000);

                     // Ensure we capture totalReviews if missed from list page
                     let totalRevOnDetail = await detailPage.evaluate(() => {
                         const headerText = document.body.innerText.substring(0, 2000);
                         const match = headerText.match(/([0-9][.,][0-9])[\s\n]*\([\s\n]*([\d.,\s]+)[\s\n]*\)/) || headerText.match(/([\d.,]+)\s*đánh giá/i) || headerText.match(/\(([\d.,]+)\)/);
                         if (match && match.length > 2) return parseInt(match[2].replace(/[\s.,]/g, ''));
                         if (match && match.length > 1) return parseInt(match[1].replace(/[\s.,]/g, ''));
                         return null;
                     });

                     if (totalRevOnDetail && !extracted.totalReviews) {
                         await db.execute('UPDATE restaurant_sources SET total_reviews = ? WHERE restaurant_id = ? AND source = ?', [totalRevOnDetail, restId, 'google']);
                         extracted.totalReviews = totalRevOnDetail;
                     }

                     // Click the 'Reviews' tab if possible to load more reviews
                     try {
                         const tabs = await detailPage.$$('.hh2c6, [role="tab"]');
                         for (const tab of tabs) {
                             const text = await detailPage.evaluate(el => el.innerText, tab);
                             if (text && (text.includes('Đánh giá') || text.includes('Reviews') || text.includes('Bài đánh giá'))) {
                                 await tab.click();
                                 await sleep(3000);
                                 break;
                             }
                         }
                     } catch(e) {}

                     const reviews = await detailPage.evaluate(() => {
                         const revs = [];
                         const blocks = Array.from(document.querySelectorAll('.jJc8Def, .Wm6kRe, div[data-review-id], .GHT2ce'));
                         const seen = new Set();

                         for (const b of blocks.slice(0, 15)) {
                             const textParts = b.innerText.split('\n').map(t => t.trim()).filter(Boolean);
                             if (textParts.length < 2) continue;

                             const reviewer_name = b.querySelector('.d4r55')?.innerText || textParts[0];
                             const review_time = b.querySelector('.rsqaWe')?.innerText || textParts.find(t => t.includes('trước') || t.includes('ago') || t.includes('năm') || t.includes('tháng') || t.includes('ngày') || t.includes('giờ'));

                             let content = b.querySelector('.wiI7pd')?.innerText || b.querySelector('.MyEned')?.innerText;

                             if(!content) {
                                const longest = textParts.reduce((a, b) => a.length > b.length ? a : b, "");
                                if (longest && longest.length > 20) content = longest;
                             }

                             if (reviewer_name && !seen.has(reviewer_name)) {
                                 seen.add(reviewer_name);
                                 revs.push({ reviewer_name, review_time, content: content || '' });
                             }
                         }
                         return revs;
                     });

                     // Xoá các review cũ để tránh bị lặp khi insert lại
                     await db.execute('DELETE FROM reviews WHERE restaurant_id = ?', [restId]);

                     for (const r of reviews) {
                         await db.execute(
                             'INSERT INTO reviews (restaurant_id, reviewer_name, content, review_time) VALUES (?, ?, ?, ?)',
                             [restId, r.reviewer_name, r.content || '', r.review_time || '']
                         );
                     }
                     extracted.reviews_saved = reviews.length;
                     await detailPage.close();
                 } catch (e) {
                     console.error('Error fetching reviews for', extracted.name, e.message);
                 }
             }

           }
        } else {
           item.saved += 1;
        }
      }
      item.status = 'done';
    } catch (e) {
      console.error('Error for query', qObj, e.message);
      item.status = 'error';
      item.errors.push(e.message);
    }
    progress.push(item);
  }
  await browser.close();
  return progress;
}
if (require.main === module) {
  if (!minimist) { console.error('minimist not installed.'); process.exit(1); }
  const argv = minimist(process.argv.slice(2));
  let queries = [];
  try {
    if (argv.q || argv.query) { queries = [String(argv.q || argv.query)]; }
    else if (argv.queries) { queries = JSON.parse(argv.queries); }
  } catch (e) {
    queries = [argv.queries || ''];
  }
  if (!queries.length) { console.error('Provide --query="restaurants in Hanoi"'); process.exit(1); }

  // Xử lý `--grid` chia nhỏ thành phố ra nhiều search urls
  if (argv.grid) {
      console.log('Chế độ Grid Crawl được kích hoạt...');
      const gridQueries = [];
      // Toạ độ mặc định quét khu vực Hà Nội (từ Tây Hồ đến Thanh Xuân, Cầu Giấy đến Long Biên...)
      // Có thể tinh chỉnh step tuỳ độ sâu
      const minLat = 20.950, maxLat = 21.080, stepLat = 0.015;
      const minLng = 105.750, maxLng = 105.880, stepLng = 0.015;

      for (const q of queries) {
          for (let lat = minLat; lat <= maxLat; lat += stepLat) {
              for (let lng = minLng; lng <= maxLng; lng += stepLng) {
                  // zoom 15z hoặc 16z
                  gridQueries.push(`${q}|@${lat.toFixed(4)},${lng.toFixed(4)},15z`);
              }
          }
      }
      queries = gridQueries;
      console.log(`Đã sinh ra ${queries.length} toạ độ lưới để quét Toàn Thành Phố.`);
  }

  const options = { headless: argv.headless !== 'false', limit: argv.limit ? Number(argv.limit) : 5, dryRun: argv.dryRun === 'true' };
  runCrawl(queries, options).then(p => { 
      console.log('Crawl finished:', JSON.stringify(p, null, 2)); 
      process.exit(0); 
  }).catch(err => { 
      console.error(err); process.exit(2); 
  });
}
module.exports = { runCrawl, upsertRestaurant, db, sleep };
