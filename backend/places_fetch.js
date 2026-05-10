// places_fetch.js
// Usage:
//   powershell: $env:GOOGLE_API_KEY='YOUR_KEY'; node places_fetch.js "Phở Thìn 13 Lò Đúc, Hà Nội"

const axios = require('axios');
const mysql = require('mysql2/promise');

const DB_CFG = {
  host: process.env.DB_HOST || 'localhost',
  user: process.env.DB_USER || 'root',
  password: process.env.DB_PASS || '101203',
  database: process.env.DB_NAME || 'do_an',
};

const API_KEY = process.env.GOOGLE_API_KEY;
if (!API_KEY) {
  console.error('Missing GOOGLE_API_KEY environment variable');
  process.exit(1);
}

async function fetchPlace(query) {
  const txtUrl = `https://maps.googleapis.com/maps/api/place/textsearch/json?query=${encodeURIComponent(query)}&key=${API_KEY}&region=vn`;
  const txtResp = await axios.get(txtUrl, { timeout: 15000 });
  if (!txtResp.data || !txtResp.data.results || txtResp.data.results.length === 0) return null;
  const r = txtResp.data.results[0];
  const placeId = r.place_id;

  const fields = ['name','formatted_address','geometry','rating','user_ratings_total','place_id'].join(',');
  const detailsUrl = `https://maps.googleapis.com/maps/api/place/details/json?place_id=${placeId}&fields=${fields}&key=${API_KEY}`;
  const detResp = await axios.get(detailsUrl, { timeout: 15000 });
  const det = detResp.data && detResp.data.result ? detResp.data.result : r;

  return {
    name: det.name || r.name,
    address: det.formatted_address || r.formatted_address || null,
    lat: det.geometry && det.geometry.location ? det.geometry.location.lat : (r.geometry && r.geometry.location ? r.geometry.location.lat : null),
    lng: det.geometry && det.geometry.location ? det.geometry.location.lng : (r.geometry && r.geometry.location ? r.geometry.location.lng : null),
    placeId: det.place_id || placeId,
    rating: det.rating || r.rating || null,
    total_reviews: det.user_ratings_total || r.user_ratings_total || 0,
  };
}

async function upsertRestaurant(db, obj) {
  // Try to match by placeId if you have the column, else fallback to name+address
  try {
    const [cols] = await db.execute("SELECT COLUMN_NAME FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = ? AND TABLE_NAME = 'restaurants' AND COLUMN_NAME = 'place_id'", [DB_CFG.database]);
    const hasPlaceId = Array.isArray(cols) && cols.length > 0;
    if (hasPlaceId) {
      // upsert by place_id
      const sql = `INSERT INTO restaurants (place_id, name, address, latitude, longitude) VALUES (?, ?, ?, ?, ?) ON DUPLICATE KEY UPDATE name = VALUES(name), address = VALUES(address), latitude = VALUES(latitude), longitude = VALUES(longitude)`;
      const [res] = await db.execute(sql, [obj.placeId, obj.name, obj.address, obj.lat, obj.lng]);
      if (res.insertId && res.insertId > 0) return res.insertId;
      const [rows] = await db.execute('SELECT id FROM restaurants WHERE place_id = ? LIMIT 1', [obj.placeId]);
      if (rows && rows[0]) return rows[0].id;
    }
    // fallback: match by name+address
    const [rows2] = await db.execute('SELECT id FROM restaurants WHERE name = ? AND address = ? LIMIT 1', [obj.name, obj.address]);
    if (rows2 && rows2.length > 0) {
      const id = rows2[0].id;
      await db.execute('UPDATE restaurants SET latitude = ?, longitude = ? WHERE id = ?', [obj.lat, obj.lng, id]);
      return id;
    }
    const [res2] = await db.execute('INSERT INTO restaurants (name, address, latitude, longitude) VALUES (?, ?, ?, ?)', [obj.name, obj.address, obj.lat, obj.lng]);
    return res2.insertId;
  } catch (e) {
    throw e;
  }
}

async function main() {
  const args = process.argv.slice(2);
  if (args.length === 0) {
    console.log('Usage: node places_fetch.js "Phở Thìn 13 Lò Đúc, Hà Nội"');
    process.exit(1);
  }
  const query = args.join(' ');
  console.log('Query:', query);
  const obj = await fetchPlace(query);
  if (!obj) {
    console.log('No place found for query');
    process.exit(0);
  }
  console.log('Found:', obj);
  const db = await mysql.createConnection(DB_CFG);
  const id = await upsertRestaurant(db, obj);
  console.log('Inserted/Updated restaurant id:', id);
  // also upsert ratings_summary if table exists
  try {
    await db.execute('INSERT INTO ratings_summary (restaurant_id, rating, total_reviews) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE rating=VALUES(rating), total_reviews=VALUES(total_reviews)', [id, obj.rating, obj.total_reviews]);
  } catch (e) {
    // ignore
  }
  await db.end();
}

if (require.main === module) {
  main().catch(e => { console.error(e); process.exit(2); });
}

// Export functions for programmatic use
module.exports = {
  fetchPlace,
  upsertRestaurant,
};

