require('dotenv').config();
console.log('Starting server...');
const express = require("express");
const mysql = require("mysql2");
const cors = require("cors");
const multer = require('multer');
const path = require('path');
const fs = require('fs');
const crypto = require('crypto');

const { OAuth2Client } = require('google-auth-library');
const client = new OAuth2Client(process.env.GOOGLE_CLIENT_ID);
const app = express();
console.log('server.js loaded: posts insert guard active');

// Enable CORS for all origins and common methods/headers (including preflight)
app.use(cors({
  origin: '*',
  methods: ['GET','POST','PUT','DELETE','OPTIONS'],
  allowedHeaders: ['Content-Type', 'Authorization', 'x-user-id'],
  exposedHeaders: ['Content-Type']
}));
// respond to OPTIONS preflight handled by app.use(cors(...)) above
// (removed app.options('*', ...) because some path-to-regexp versions reject '*')

// Log preflight OPTIONS requests for debugging
app.use((req, res, next) => {
  if (req.method === 'OPTIONS') {
    console.log('OPTIONS preflight for', req.path, 'headers:', req.headers);
  }
  next();
});

// gg authen

// Log every incoming request for easier debugging of 404s and routing
app.use((req, res, next) => {
  try {
    console.log(`[REQ] ${new Date().toISOString()} ${req.method} ${req.originalUrl} headers=${JSON.stringify(req.headers)}`);
  } catch (e) {
    console.log('[REQ] could not stringify headers');
  }
  next();
});

app.use(express.json());

// --- OpenStreetMap Nominatim proxy endpoints ---
// These endpoints call OpenStreetMap Nominatim API, which is free and doesn't require an API key.
const https = require('https');
const querystring = require('querystring');

app.get('/places/autocomplete', (req, res) => {
  const input = req.query.input;
  if (!input) return res.status(400).json({ error: 'Missing input' });

  // Use Nominatim API (free, no API key needed)
  const qs = querystring.stringify({ format: 'json', q: input, limit: 5, countrycodes: 'VN' });
  const options = {
    hostname: 'nominatim.openstreetmap.org',
    path: '/search?' + qs,
    method: 'GET',
    headers: {
      'User-Agent': 'FoodReviewApp/1.0',
      'Referer': 'https://nominatim.openstreetmap.org/ui/search.html'
    }
  };

  console.log('Calling Nominatim API with qs:', qs);
  const r = https.request(options, (nominatimRes) => {
    console.log('Nominatim response status:', nominatimRes.statusCode);
    let data = '';
    nominatimRes.on('data', (chunk) => data += chunk);
    nominatimRes.on('end', () => {
      console.log('Nominatim raw data length:', data.length);
      if (nominatimRes.statusCode !== 200) {
        console.error('Nominatim returned non-200 status:', nominatimRes.statusCode, 'data:', data.slice(0, 200));
        return res.status(500).json({ error: 'Nominatim API returned status ' + nominatimRes.statusCode });
      }
      try {
        const parsed = JSON.parse(data);
        console.log('Parsed results count:', parsed.length);
        const predictions = parsed.map(item => ({
          description: item.display_name,
          place_id: item.osm_id.toString(),
          lat: item.lat,
          lng: item.lon
        }));
        return res.json({ predictions });
      } catch (e) {
        console.error('Failed to parse Nominatim response:', e, 'data preview:', data.slice(0, 100));
        return res.json({ predictions: [] });
      }
    });
  });

  r.on('error', (err) => {
    console.error('Error calling Nominatim:', err);
    return res.status(500).json({ error: 'Error calling Nominatim' });
  });
  r.end();
});


// Ensure uploads folder exists
const uploadsDir = path.join(__dirname, 'uploads');
if (!fs.existsSync(uploadsDir)) {
  fs.mkdirSync(uploadsDir);
}

// Serve uploaded files
app.use('/uploads', express.static(uploadsDir));

// Configure multer storage
const storage = multer.diskStorage({
  destination: function (req, file, cb) {
    cb(null, uploadsDir);
  },
  filename: function (req, file, cb) {
    const unique = Date.now() + '-' + Math.round(Math.random() * 1E9);
    const safe = file.originalname.replace(/[^a-zA-Z0-9.\-]/g, '_');
    cb(null, unique + '-' + safe);
  }
});
const upload = multer({ storage: storage });

// Upload endpoint
app.post('/upload', upload.single('file'), (req, res) => {
  console.log('/upload received file:', req.file && req.file.filename);
  if (!req.file) return res.status(400).json({ error: 'No file uploaded' });
  const publicPath = req.file.filename;
  res.json({ path: publicPath });
});

const db = mysql.createConnection({
  host: "localhost",
  user: "root",
  password: "101203",
  database: "do_an"
});

db.connect((err) => {
  if (err) {
    console.error('DB connect error:', err);
    process.exit(1);
  } else {
    console.log('DB connected');
    // call after DB connect
    ensureUsersColumns();
    ensurePostsPriceColumn();
    ensurePostsAddressColumns();
    ensurePostsImageColumnCapacity();
    ensureSharesTable();
    ensureNotificationsTable();
    ensureAdminUser();
  }
});

const ensureSharesTable = () => {
  const sql = `
    CREATE TABLE IF NOT EXISTS shares (
      id INT AUTO_INCREMENT PRIMARY KEY,
      user_id INT NOT NULL,
      post_id INT NOT NULL,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      INDEX idx_shares_post_id (post_id),
      INDEX idx_shares_user_id (user_id)
    )
  `;
  db.query(sql, (err) => {
    if (err) console.error('Failed to ensure shares table:', err);
    else console.log('shares table ready');
  });
};

const ensureNotificationsTable = () => {
  const sql = `
    CREATE TABLE IF NOT EXISTS notifications (
      id INT AUTO_INCREMENT PRIMARY KEY,
      user_id INT NOT NULL,
      actor_user_id INT NULL,
      post_id INT NULL,
      comment_id INT NULL,
      type VARCHAR(50) NOT NULL,
      message TEXT NOT NULL,
      is_read TINYINT(1) DEFAULT 0,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      INDEX idx_notifications_user_id (user_id),
      INDEX idx_notifications_is_read (is_read),
      INDEX idx_notifications_post_id (post_id)
    )
  `;
  db.query(sql, (err) => {
    if (err) console.error('Failed to ensure notifications table:', err);
    else console.log('notifications table ready');
  });
};

// removed nodemailer/email verification code - registration/login operate without email confirmation

// Ensure posts.price column exists - add if missing
const ensurePostsPriceColumn = () => {
  const checkSql = `SELECT COLUMN_NAME, DATA_TYPE, CHARACTER_MAXIMUM_LENGTH FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = ? AND TABLE_NAME = 'posts' AND COLUMN_NAME = 'price' LIMIT 1`;
  db.query(checkSql, [db.config.database], (checkErr, checkRes) => {
    if (checkErr) {
      console.error('Failed to check posts.price column:', checkErr);
      return;
    }
    if (!checkRes || checkRes.length === 0) {
      db.query("ALTER TABLE posts ADD COLUMN price VARCHAR(255)", (addErr) => {
        if (addErr) console.error('Failed to add price column to posts:', addErr);
        else console.log('Added posts.price column');
      });
    } else {
      const dataType = String(checkRes[0].DATA_TYPE || '').toLowerCase();
      const isStringType = dataType === 'varchar' || dataType === 'text' || dataType === 'longtext' || dataType === 'mediumtext';
      if (isStringType) {
        console.log('posts.price column already exists and supports text');
        return;
      }

      db.query('ALTER TABLE posts MODIFY COLUMN price VARCHAR(255)', (alterErr) => {
        if (alterErr) console.error('Failed to alter posts.price column to VARCHAR(255):', alterErr);
        else console.log(`Altered posts.price from ${dataType} to VARCHAR(255)`);
      });
    }
  });
};

// Ensure posts.image can store long JSON arrays/URLs from multiple uploads.
const ensurePostsImageColumnCapacity = () => {
  const checkSql = `SELECT DATA_TYPE, CHARACTER_MAXIMUM_LENGTH FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = ? AND TABLE_NAME = 'posts' AND COLUMN_NAME = 'image' LIMIT 1`;
  db.query(checkSql, [db.config.database], (checkErr, checkRes) => {
    if (checkErr) {
      console.error('Failed to check posts.image column type:', checkErr);
      return;
    }

    if (!checkRes || checkRes.length === 0) {
      // Column does not exist; keep current behavior and let insert errors surface.
      console.warn('posts.image column not found while checking capacity');
      return;
    }

    const dataType = String(checkRes[0].DATA_TYPE || '').toLowerCase();
    const maxLen = Number(checkRes[0].CHARACTER_MAXIMUM_LENGTH || 0);
    const shouldAlter = dataType === 'varchar' && maxLen > 0 && maxLen < 2048;

    if (!shouldAlter) {
      console.log(`posts.image column type is ${dataType}${maxLen ? `(${maxLen})` : ''}`);
      return;
    }

    db.query('ALTER TABLE posts MODIFY COLUMN image TEXT', (alterErr) => {
      if (alterErr) {
        console.error('Failed to alter posts.image to TEXT:', alterErr);
      } else {
        console.log('Altered posts.image column to TEXT');
      }
    });
  });
};

// Ensure posts.address, lat, lng columns exist - add if missing
const ensurePostsAddressColumns = () => {
  const columns = ['address', 'lat', 'lng'];
  columns.forEach(col => {
    const checkSql = `SELECT COLUMN_NAME FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = ? AND TABLE_NAME = 'posts' AND COLUMN_NAME = ? LIMIT 1`;
    db.query(checkSql, [db.config.database, col], (checkErr, checkRes) => {
      if (checkErr) {
        console.error(`Failed to check posts.${col} column:`, checkErr);
        return;
      }
      if (!checkRes || checkRes.length === 0) {
        let alterSql;
        if (col === 'address') alterSql = "ALTER TABLE posts ADD COLUMN address TEXT";
        else if (col === 'lat') alterSql = "ALTER TABLE posts ADD COLUMN lat DOUBLE";
        else if (col === 'lng') alterSql = "ALTER TABLE posts ADD COLUMN lng DOUBLE";
        db.query(alterSql, (addErr) => {
          if (addErr) console.error(`Failed to add ${col} column to posts:`, addErr);
          else console.log(`Added posts.${col} column`);
        });
      } else {
        console.log(`posts.${col} column already exists`);
      }
    });
  });
};

// Ensure users.avatar and users.dob columns exist - add if missing and migrate from 'avt'/'birth_date' if present
const ensureUsersColumns = () => {
  // check for avatar/dob/birth_date/avt columns
  const colsSql = `SELECT COLUMN_NAME FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = ? AND TABLE_NAME = 'users'`;
  db.query(colsSql, [db.config.database], (err, colsRes) => {
    if (err) {
      console.error('Failed to check users table columns:', err);
      return;
    }
    const cols = (colsRes || []).map(r => (r.COLUMN_NAME || r.column_name || '').toLowerCase());

    const hasAvatar = cols.includes('avatar');
    const hasAvt = cols.includes('avt');
    const hasDob = cols.includes('dob');
    const hasBirthDate = cols.includes('birth_date');
    const hasEmailVerified = cols.includes('email_verified');

    // add avatar column if missing
    if (!hasAvatar) {
      db.query("ALTER TABLE users ADD COLUMN avatar VARCHAR(255)", (addErr) => {
        if (addErr) console.error('Failed to add avatar column to users:', addErr);
        else console.log('Added users.avatar column');

        // if avt column exists, copy its values into avatar
        if (hasAvt) {
          db.query("UPDATE users SET avatar = avt WHERE avt IS NOT NULL", (copyErr) => {
            if (copyErr) console.error('Failed to migrate avt -> avatar:', copyErr);
            else console.log('Migrated users.avt -> users.avatar');
          });
        }
      });
    } else {
      // avatar exists, but if avt exists and avatar is empty, copy
      if (hasAvt) {
        db.query("UPDATE users SET avatar = avt WHERE (avatar IS NULL OR avatar = '') AND (avt IS NOT NULL AND avt != '')", (copyErr) => {
          if (copyErr) console.error('Failed to migrate avt -> avatar (existing avatar):', copyErr);
          else console.log('Migrated users.avt -> users.avatar for empty avatar rows');
        });
      }
    }

    // add dob column if missing
    if (!hasDob) {
      db.query("ALTER TABLE users ADD COLUMN dob VARCHAR(255)", (addErr2) => {
        if (addErr2) console.error('Failed to add dob column to users:', addErr2);
        else console.log('Added users.dob column');

        // if birth_date column exists (DATE), copy formatted value into dob
        if (hasBirthDate) {
          db.query("UPDATE users SET dob = DATE_FORMAT(birth_date, '%Y-%m-%d') WHERE birth_date IS NOT NULL", (copyErr2) => {
            if (copyErr2) console.error('Failed to migrate birth_date -> dob:', copyErr2);
            else console.log('Migrated users.birth_date -> users.dob');
          });
        }
      });
    } else {
      // dob exists, but if birth_date exists and dob empty, copy
      if (hasBirthDate) {
        db.query("UPDATE users SET dob = DATE_FORMAT(birth_date, '%Y-%m-%d') WHERE (dob IS NULL OR dob = '') AND birth_date IS NOT NULL", (copyErr2) => {
          if (copyErr2) console.error('Failed to migrate birth_date -> dob (existing dob):', copyErr2);
          else console.log('Migrated users.birth_date -> users.dob for empty dob rows');
        });
      }
    }

    // add email_verified column if missing
    if (!hasEmailVerified) {
      db.query("ALTER TABLE users ADD COLUMN email_verified TINYINT(1) DEFAULT 1", (addErr3) => {
        if (addErr3) console.error('Failed to add email_verified column to users:', addErr3);
        else console.log('Added users.email_verified column');
      });
    }
  });
};

// Ensure admin user exists
const ensureAdminUser = () => {
  db.query('SELECT id, password, role FROM users WHERE email = ? LIMIT 1', ['admin@gmail.com'], (err, results) => {
    if (err) {
      console.error('Error checking for admin user:', err);
      return;
    }
    if (!results || results.length === 0) {
      db.query('INSERT INTO users (name, email, password, role) VALUES (?, ?, ?, ?)', ['Admin', 'admin@gmail.com', 'admin123', 'admin'], (insertErr) => {
        if (insertErr) {
          console.error('Error creating admin user:', insertErr);
        } else {
          console.log('Admin user created: admin@gmail.com / admin123');
        }
      });
    } else {
      const row = results[0];
      if (row.password !== 'admin123' || (row.role || '').toLowerCase() != 'admin') {
        db.query('UPDATE users SET password = ?, role = ?, email_verified = 1 WHERE email = ?', ['admin123', 'admin', 'admin@gmail.com'], (updateErr) => {
          if (updateErr) {
            console.error('Error updating admin user:', updateErr);
          } else {
            console.log('Admin user updated: admin@gmail.com / admin123');
          }
        });
      } else {
        db.query('UPDATE users SET email_verified = 1 WHERE email = ?', ['admin@gmail.com'], (updateErr2) => {
          if (updateErr2) console.error('Error updating admin verification:', updateErr2);
        });
        console.log('Admin user already exists');
      }
    }
  });
};

// email verification endpoints removed

// Add registration endpoint
app.post('/users', (req, res) => {
  console.log('POST /users body:', req.body);
  const { name, email, password, role } = req.body;

  if (!name || !email || !password) {
    return res.status(400).json({ error: 'Missing name, email, or password' });
  }

  // Removed email verification check - allow direct registration

  const userRole = role || 'user'; // default to 'user' if not provided
  const query = 'INSERT INTO users (name, email, password, role, email_verified) VALUES (?, ?, ?, ?, 1)';
  db.query(query, [name, email, password, userRole], (err, result) => {
    if (err) {
      console.error('DB insert error:', err);
      return res.status(500).json({ error: 'Database error' });
    }

    res.status(201).json({ id: result.insertId });
  });
});

// Add login endpoint
app.post('/login', (req, res) => {
  console.log('POST /login body:', req.body);
  const { email, password } = req.body;

  if (!email || !password) {
    return res.status(400).json({ success: false, error: 'Missing email or password' });
  }

  const query = 'SELECT id, name, email, password, avatar, role, email_verified FROM users WHERE email = ? LIMIT 1';
  db.query(query, [email], (err, results) => {
    if (err) {
      console.error('DB select error:', err);
      return res.status(500).json({ success: false, error: 'Database error' });
    }

    if (!results || results.length === 0) {
      return res.status(401).json({ success: false, error: 'Invalid credentials' });
    }

    const user = results[0];
    // Removed email verification check - allow login without verification
    // Note: passwords stored in plaintext in this simple example
    if (user.password === password) {
      // do not return password
      return res.json({ success: true, user: { id: user.id, name: user.name, email: user.email, avatar: user.avatar, role: user.role } });
    } else {
      return res.status(401).json({ success: false, error: 'Invalid credentials' });
    }
  });
});

// List users for admin screens (exclude password)
app.get('/users', (req, res) => {
  db.query('SELECT id, name, email, avatar, role, dob, created_at FROM users ORDER BY id DESC', (err, results) => {
    if (err) {
      console.error('DB select users error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    return res.json(results || []);
  });
});

// Add posts endpoints: GET /posts and POST /posts
app.get('/posts', (req, res) => {
  console.log('GET /posts');
  const search = req.query.search;
  // Allow development/testing to fetch all posts (including pending) by passing ?all=1 or ?all=true
  const showAll = req.query.all === '1' || String(req.query.all).toLowerCase() === 'true';
  let query = `SELECT p.*, u.name as user_name, u.email as user_email, u.avatar as user_avatar FROM posts p LEFT JOIN users u ON p.user_id = u.id`;
  let params = [];
  if (search && search.trim()) {
    const searchTerm = '%' + search.trim() + '%';
    query += ` WHERE (p.food_name LIKE ? OR p.restaurant_name LIKE ? OR p.price LIKE ? OR u.name LIKE ?)` + (showAll ? '' : ` AND p.status = 'approved'`);
    params = [searchTerm, searchTerm, searchTerm, searchTerm];
  } else {
    query += showAll ? '' : ` WHERE p.status = 'approved'`;
  }
  query += ` ORDER BY p.created_at DESC`;
  db.query(query, params, (err, results) => {
    if (err) {
      console.error('DB select posts error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    const baseOrigin = `${req.protocol}://${req.get('host')}`;
    // Normalize image and avatar URLs
    const normalizedResults = (results || []).map(post => {
      const normalized = { ...post };
      if (normalized.image && typeof normalized.image === 'string') {
        // If it's a JSON array, parse it
        try {
          const images = JSON.parse(normalized.image);
          if (Array.isArray(images)) {
            normalized.image = images.map(img => {
              if (typeof img === 'string' && !img.startsWith('http') && !img.includes('://')) {
                return `${baseOrigin}/uploads/${img.replace(/^\/+/, '')}`;
              }
              return img;
            });
          }
        } catch (e) {
          // If it's a single string filename
          if (!normalized.image.startsWith('http') && !normalized.image.includes('://')) {
            normalized.image = `${baseOrigin}/uploads/${normalized.image.replace(/^\/+/, '')}`;
          }
        }
      }
      if (normalized.user_avatar && typeof normalized.user_avatar === 'string' && !normalized.user_avatar.startsWith('http') && !normalized.user_avatar.includes('://')) {
        normalized.user_avatar = `${baseOrigin}/uploads/${normalized.user_avatar.replace(/^\/+/, '')}`;
      }
      return normalized;
    });
    res.json(normalizedResults);
  });
});

// Serve a simple HTML page for individual post URLs with Open Graph meta tags
app.get('/posts/:id', (req, res) => {
  const id = req.params.id;
  const accept = req.get('accept') || '';

  db.query(`SELECT p.*, u.name as user_name, u.avatar as user_avatar FROM posts p LEFT JOIN users u ON p.user_id = u.id WHERE p.id = ? LIMIT 1`, [id], (err, results) => {
    if (err) {
      console.error('DB select post by id error:', err);
      return res.status(500).send('Server error');
    }
    if (!results || results.length === 0) return res.status(404).send('Post not found');

    const post = results[0];
    // If client expects JSON, return JSON
    if (accept.includes('application/json')) {
      return res.json(post);
    }

    // Build absolute image URL if present
    let imageUrl = '';
    if (post.image) {
      try {
        const s = post.image.toString();
        if (s.startsWith('http')) imageUrl = s;
        else if (s.startsWith('/')) imageUrl = req.protocol + '://' + req.get('host') + s;
        else imageUrl = req.protocol + '://' + req.get('host') + '/' + s;
      } catch (e) {
        imageUrl = '';
      }
    }

    const titleParts = [];
    if (post.restaurant_name) titleParts.push(post.restaurant_name);
    if (post.food_name) titleParts.push(post.food_name);
    const title = titleParts.join(' • ') || 'Post';
    const desc = post.content ? post.content.toString().slice(0, 200) : '';
    const url = req.protocol + '://' + req.get('host') + req.originalUrl;
    const imageTag = imageUrl ? `<meta property="og:image" content="${imageUrl}" />` : '';

    const html = `<!doctype html>
<html>
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>${escapeHtml(title)}</title>
  <meta property="og:title" content="${escapeHtml(title)}" />
  <meta property="og:description" content="${escapeHtml(desc)}" />
  <meta property="og:url" content="${escapeHtml(url)}" />
  ${imageTag}
</head>
<body>
  <h1>${escapeHtml(title)}</h1>
  ${imageUrl ? `<img src="${imageUrl}" style="max-width:100%;height:auto" />` : ''}
  <p>${escapeHtml(post.content || '')}</p>
  <p>Posted by: ${escapeHtml(post.user_name || 'Unknown')}</p>
</body>
</html>`;

    res.send(html);
  });
});

// small helper to escape HTML
function escapeHtml(str) {
  if (!str) return '';
  return String(str)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function escapeRegex(str) {
  return String(str || '').replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function normalizeMentionText(str) {
  return String(str || '')
    .toLowerCase()
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/\\u0111/g, 'd')
    .replace(/\\u0110/g, 'd');
}

function getUserNameById(userId) {
  return new Promise((resolve) => {
    if (!userId) return resolve(null);
    db.query('SELECT name FROM users WHERE id = ? LIMIT 1', [userId], (err, results) => {
      if (err || !results || !results[0]) return resolve(null);
      resolve(results[0].name ? String(results[0].name) : null);
    });
  });
}

function getPostSummary(postId) {
  return new Promise((resolve) => {
    if (!postId) return resolve(null);
    db.query(
      'SELECT id, user_id, restaurant_name, food_name FROM posts WHERE id = ? LIMIT 1',
      [postId],
      (err, results) => {
        if (err || !results || !results[0]) return resolve(null);
        resolve(results[0]);
      }
    );
  });
}

function createNotification({ userId, actorUserId = null, postId = null, commentId = null, type, message }) {
  return new Promise((resolve) => {
    if (!userId || !type || !message) return resolve(null);
    if (actorUserId && Number(actorUserId) === Number(userId) && type !== 'post_approved' && type !== 'post_rejected') {
      return resolve(null);
    }

    const sql = `
      INSERT INTO notifications (user_id, actor_user_id, post_id, comment_id, type, message)
      VALUES (?, ?, ?, ?, ?, ?)
    `;
    db.query(sql, [userId, actorUserId || null, postId || null, commentId || null, type, message], (err, result) => {
      if (err) {
        console.error('DB insert notification error:', err);
        return resolve(null);
      }
      resolve(result.insertId);
    });
  });
}

async function notifyTaggedUsers({ content, actorUserId, postId, commentId }) {
  if (!content) return;
  const actorId = Number(actorUserId || 0);
  const users = await new Promise((resolve) => {
    db.query('SELECT id, name FROM users WHERE id <> ?', [actorId || 0], (err, rows) => {
      if (err || !rows) return resolve([]);
      resolve(rows);
    });
  });
  if (!Array.isArray(users) || users.length === 0) return;

  const actorName = await getUserNameById(actorId);
  const normalizedContent = normalizeMentionText(content);
  const notified = new Set();

  for (const user of users) {
    const name = String(user.name || '').trim();
    if (!name) continue;
    const normalizedName = normalizeMentionText(name);
    const pattern = new RegExp(`@${escapeRegex(normalizedName)}(?![a-z0-9_])`, 'i');
    if (!pattern.test(normalizedContent)) continue;
    const taggedUserId = Number(user.id || 0);
    if (!taggedUserId || notified.has(taggedUserId)) continue;
    notified.add(taggedUserId);
    const message = actorName
      ? `${actorName} đã tag bạn trong một bình luận`
      : 'Có người đã tag bạn trong một bình luận';
    await createNotification({
      userId: taggedUserId,
      actorUserId: actorId || null,
      postId,
      commentId,
      type: 'comment_tag',
      message,
    });
  }
}


app.post('/posts', (req, res) => {
  const { user_id, restaurant_name, food_name, rating, content, image, price, address, lat, lng } = req.body;

  if (!user_id || !restaurant_name || !food_name) {
    return res.status(400).json({ error: 'Missing required fields: user_id, restaurant_name, food_name' });
  }

  // Ensure image is stored as a single string value in the DB.
  let imageToStore = null;
  if (typeof image === 'string') {
    imageToStore = image;
  } else if (image !== undefined && image !== null) {
    imageToStore = JSON.stringify(image);
  }

  const safeImageValue = (imageToStore === undefined || imageToStore === null)
    ? null
    : (typeof imageToStore === 'string' ? imageToStore : JSON.stringify(imageToStore));
  console.log('POST /posts image param:', {
    type: typeof image,
    isArray: Array.isArray(image),
    storedType: typeof safeImageValue,
  });

  // Normalize price to string or null
  let priceToStore = null;
  try {
    if (price !== undefined && price !== null) {
      priceToStore = String(price);
    }
  } catch (e) {
    console.error('Error normalizing price:', e);
  }

  const values = [
    user_id,
    restaurant_name,
    food_name,
    rating || null,
    content || null,
    safeImageValue,
    priceToStore || null,
    'pending',
    address || null,
    lat || null,
    lng || null
  ];
  console.log('POST /posts values types:', values.map(v => (v === null ? 'null' : typeof v)));
  console.log('POST /posts image value preview:',
    safeImageValue && typeof safeImageValue === 'string'
      ? safeImageValue.slice(0, 60)
      : safeImageValue
  );

  const query = 'INSERT INTO posts (user_id, restaurant_name, food_name, rating, content, image, price, status, address, lat, lng) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)';
  db.query(query, values, (err, result) => {
    if (err) {
      // Be forgiving when legacy schemas still have short VARCHAR columns.
      if (err.code === 'ER_DATA_TOO_LONG' || err.code === 'WARN_DATA_TRUNCATED') {
        const compactImage = Array.isArray(image)
          ? (image.length > 0 ? String(image[0]) : null)
          : (typeof image === 'string' ? image : null);
        const safeCompactImage = compactImage && compactImage.length > 1000
          ? compactImage.slice(0, 1000)
          : compactImage;
        const compactContent = (content && String(content).length > 2000)
          ? String(content).slice(0, 2000)
          : (content || null);

        const compactPrice = (typeof priceToStore === 'string' && priceToStore.length > 255)
          ? priceToStore.slice(0, 255)
          : (priceToStore || null);

        const fallbackValues = [
          user_id,
          restaurant_name,
          food_name,
          rating || null,
          compactContent,
          safeCompactImage,
          compactPrice,
          'pending',
          address || null,
          lat || null,
          lng || null,
        ];

        return db.query(query, fallbackValues, (retryErr, retryResult) => {
          if (retryErr) {
            console.error('DB insert post retry error:', retryErr);
            return res.status(500).json({
              error: 'Database error',
              code: retryErr.code,
              errno: retryErr.errno,
              sqlState: retryErr.sqlState,
              sqlMessage: retryErr.sqlMessage,
            });
          }
          return res.status(201).json({ id: retryResult.insertId, warning: 'Post saved with compact image/content data' });
        });
      }

      console.error('DB insert post error:', err);
      // Send back the actual SQL error to the client for easier debugging
      return res.status(500).json({
        error: 'Database error',
        code: err.code,
        errno: err.errno,
        sqlState: err.sqlState,
        sqlMessage: err.sqlMessage,
        sql: err.sql,
      });
    }
    res.status(201).json({ id: result.insertId });
  });
});

app.put('/posts/:id', (req, res) => {
  const id = req.params.id;
  const requester = req.body.user_id || req.query.user_id || req.get('x-user-id');
  const { restaurant_name, food_name, rating, content, image, price, address, lat, lng } = req.body;

  if (!requester) {
    return res.status(400).json({ error: 'Missing user_id' });
  }
  if (!restaurant_name || !food_name) {
    return res.status(400).json({ error: 'Missing required fields: restaurant_name, food_name' });
  }

  db.query('SELECT user_id FROM posts WHERE id = ? LIMIT 1', [id], (err, results) => {
    if (err) {
      console.error('DB select post for update error:', err);
      return res.status(500).json({ error: 'Database error' });
    }

    if (!results || results.length === 0) {
      return res.status(404).json({ error: 'Post not found' });
    }

    const ownerId = Number(results[0].user_id);
    const requesterId = Number(requester);
    if (isNaN(requesterId) || requesterId !== ownerId) {
      return res.status(403).json({ error: 'Forbidden: only the post owner can update this post' });
    }

    let imageToStore = null;
    if (typeof image === 'string') {
      imageToStore = image;
    } else if (image !== undefined && image !== null) {
      imageToStore = JSON.stringify(image);
    }

    let priceToStore = null;
    try {
      if (price !== undefined && price !== null) {
        priceToStore = String(price);
      }
    } catch (e) {
      console.error('Error normalizing updated price:', e);
    }

    const query = `
      UPDATE posts
      SET restaurant_name = ?, food_name = ?, rating = ?, content = ?, image = ?, price = ?, address = ?, lat = ?, lng = ?
      WHERE id = ?
    `;
    const values = [
      restaurant_name,
      food_name,
      rating || null,
      content || null,
      imageToStore,
      priceToStore || null,
      address || null,
      lat || null,
      lng || null,
      id,
    ];

    db.query(query, values, (updateErr, result) => {
      if (updateErr) {
        console.error('DB update post error:', updateErr);
        return res.status(500).json({
          error: 'Database error',
          code: updateErr.code,
          errno: updateErr.errno,
          sqlState: updateErr.sqlState,
          sqlMessage: updateErr.sqlMessage,
        });
      }

      if (!result || result.affectedRows === 0) {
        return res.status(404).json({ error: 'Post not found' });
      }

      return res.json({ success: true });
    });
  });
});

// Delete a post by id (also remove uploaded image file if exists)
app.delete('/posts/:id', (req, res) => {
  const id = req.params.id;
  console.log('DELETE /posts/', id);

  // Determine requester id from query or header
  const requester = req.query.user_id || req.get('x-user-id');
  if (!requester) {
    return res.status(400).json({ error: 'Missing user_id (provide ?user_id= or header x-user-id)' });
  }

  // First, get the post to find image path and owner
  db.query('SELECT image, user_id FROM posts WHERE id = ? LIMIT 1', [id], (err, results) => {
    if (err) {
      console.error('DB select post error:', err);
      return res.status(500).json({ error: 'Database error' });
    }

    if (!results || results.length === 0) {
      return res.status(404).json({ error: 'Post not found' });
    }

    const row = results[0];
    const image = row.image;
    const ownerId = row.user_id;

    // Verify requester is the owner
    const reqIdNum = Number(requester);
    if (isNaN(reqIdNum) || reqIdNum !== Number(ownerId)) {
      return res.status(403).json({ error: 'Forbidden: only the post owner can delete this post' });
    }

    // First delete dependent rows in other tables (likes, comments, etc.) to satisfy FK constraints
    db.query('DELETE FROM likes WHERE post_id = ?', [id], (errLikes) => {
      if (errLikes) {
        console.error('DB delete likes error:', errLikes);
        // continue to attempt post delete; but return error if fails
        return res.status(500).json({ error: 'Database error while deleting likes' });
      }

      // Now safe to delete the DB row
      db.query('DELETE FROM posts WHERE id = ?', [id], (err2, result2) => {
       if (err2) {
         console.error('DB delete post error:', err2);
         return res.status(500).json({ error: 'Database error' });
       }

       // If image is present and points to uploads, try to remove file
       try {
         if (image && typeof image === 'string') {
           let filename = null;
           if (image.startsWith('/uploads/')) {
             filename = image.replace('/uploads/', '');
           } else {
             // possibly absolute URL
             try {
               const url = new URL(image);
               if (url.pathname && url.pathname.startsWith('/uploads/')) {
                 filename = url.pathname.replace('/uploads/', '');
               }
             } catch (e) {
               // not a valid URL
             }
           }

           if (filename) {
             const fullPath = path.join(uploadsDir, filename);
             fs.unlink(fullPath, (fsErr) => {
               if (fsErr) {
                 console.error('Failed to delete image file:', fsErr);
               } else {
                 console.log('Deleted image file:', fullPath);
               }
             });
           }
         }
       } catch (e) {
         console.error('Error while deleting image file:', e);
       }

       return res.json({ success: true });
      });
    });
     });
  });

// Add base64 upload endpoint for web fallback
app.post('/upload_base64', (req, res) => {
  console.log('POST /upload_base64 body keys:', Object.keys(req.body));
  const { filename, data } = req.body;
  if (!data) return res.status(400).json({ error: 'Missing data' });

  const safe = (filename || 'upload.jpg').replace(/[^a-zA-Z0-9.\-]/g, '_');
  const unique = Date.now() + '-' + Math.round(Math.random() * 1E9);
  const outName = unique + '-' + safe;
  const outPath = path.join(uploadsDir, outName);

  const buffer = Buffer.from(data, 'base64');
  fs.writeFile(outPath, buffer, (err) => {
    if (err) {
      console.error('Failed to write base64 file:', err);
      return res.status(500).json({ error: 'File write error' });
    }
    res.json({ path: '/uploads/' + outName });
  });
});

// Likes endpoints

// Get like count for a post
app.get('/likes/count', (req, res) => {
  const postId = req.query.post_id;
  if (!postId) return res.status(400).json({ error: 'Missing post_id' });
  db.query('SELECT COUNT(*) as count FROM likes WHERE post_id = ?', [postId], (err, results) => {
    if (err) {
      console.error('DB likes count error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    const count = results && results[0] ? results[0].count : 0;
    res.json({ count });
  });
});

// Query likes (optionally by post_id and/or user_id) - returns array of matching rows
app.get('/likes', (req, res) => {
  const { post_id, user_id } = req.query;
  const conditions = [];
  const params = [];
  if (post_id) {
    conditions.push('post_id = ?');
    params.push(post_id);
  }
  if (user_id) {
    conditions.push('user_id = ?');
    params.push(user_id);
  }
  let sql = 'SELECT * FROM likes';
  if (conditions.length > 0) sql += ' WHERE ' + conditions.join(' AND ');
  db.query(sql, params, (err, results) => {
    if (err) {
      console.error('DB likes select error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    res.json(results);
  });
});

// Create a like (user_id, post_id) - respects UNIQUE constraint
app.post('/likes', (req, res) => {
  const { user_id, post_id } = req.body;
  if (!user_id || !post_id) return res.status(400).json({ error: 'Missing user_id or post_id' });
  const sql = 'INSERT INTO likes (user_id, post_id) VALUES (?, ?)';
  db.query(sql, [user_id, post_id], async (err, result) => {
    if (err) {
      // duplicate error - treat as success
      if (err.code === 'ER_DUP_ENTRY') {
        return res.status(200).json({ success: true });
      }
      console.error('DB insert like error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    const actorName = await getUserNameById(user_id);
    const post = await getPostSummary(post_id);
    if (post && Number(post.user_id) !== Number(user_id)) {
      const subject = [post.restaurant_name, post.food_name].filter(Boolean).join(' - ');
      await createNotification({
        userId: post.user_id,
        actorUserId: user_id,
        postId: post_id,
        type: 'post_liked',
        message: actorName
          ? `${actorName} đã tim bài viết của bạn${subject ? ` về ${subject}` : ''}`
          : 'Có người đã tim bài viết của bạn',
      });
    }
    res.status(201).json({ id: result.insertId });
  });
});

// Delete a like by user_id and post_id
app.delete('/likes', (req, res) => {
  const { user_id, post_id } = req.query;
  if (!user_id || !post_id) return res.status(400).json({ error: 'Missing user_id or post_id' });
  const sql = 'DELETE FROM likes WHERE user_id = ? AND post_id = ?';
  db.query(sql, [user_id, post_id], (err, result) => {
    if (err) {
      console.error('DB delete like error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    return res.json({ success: true, affected: result.affectedRows });
  });
});

// Update user avatar: multipart/form-data with field 'file'.
app.put('/users/:id/avatar', upload.single('file'), (req, res) => {
  const userId = req.params.id;
  console.log('PUT /users/' + userId + '/avatar', req.file && req.file.filename);

  if (!req.file) return res.status(400).json({ error: 'No file uploaded' });

  // Store just the filename
  const filename = req.file.filename;

  // First get existing avatar to delete old file if applicable
  db.query('SELECT avatar FROM users WHERE id = ? LIMIT 1', [userId], (err, results) => {
    if (err) {
      console.error('DB select user avatar error:', err);
      return res.status(500).json({ error: 'Database error' });
    }

    let oldAvatar = null;
    if (results && results[0]) oldAvatar = results[0].avatar;

    // Update DB with new avatar filename
    db.query('UPDATE users SET avatar = ? WHERE id = ?', [filename, userId], (err2, result2) => {
      if (err2) {
        console.error('DB update avatar error:', err2);
        return res.status(500).json({ error: 'Database error' });
      }

      // Attempt to remove old avatar file if it was in uploads
      try {
        if (oldAvatar && typeof oldAvatar === 'string') {
          let oldFilename = null;
          if (oldAvatar.startsWith('/uploads/')) {
            oldFilename = oldAvatar.replace('/uploads/', '');
          } else if (!oldAvatar.includes('://')) {
            // If it's just a filename
            oldFilename = oldAvatar;
          } else {
            try {
              const url = new URL(oldAvatar);
              if (url.pathname && url.pathname.startsWith('/uploads/')) {
                oldFilename = url.pathname.replace('/uploads/', '');
              }
            } catch (e) {
              // not a valid URL
            }
          }

          if (oldFilename) {
            const fullPath = path.join(uploadsDir, oldFilename);
            fs.unlink(fullPath, (fsErr) => {
              if (fsErr) {
                console.error('Failed to delete old avatar file:', fsErr);
              } else {
                console.log('Deleted old avatar file:', fullPath);
              }
            });
          }
        }
      } catch (e) {
        console.error('Error while deleting old avatar file:', e);
      }

      return res.json({ success: true, avatar: filename });
    });
  });
});

// Update user avatar by providing path/url in JSON body: { path: '/uploads/xxx' }
app.post('/users/:id/avatar_path', (req, res) => {
  const userId = req.params.id;
  const p = req.body && req.body.path;
  console.log('POST /users/' + userId + '/avatar_path body:', p);
  if (!p) return res.status(400).json({ error: 'Missing path in body' });

  let avatarToStore = p;
  // If it's a full path like /uploads/filename, extract just filename
  if (typeof avatarToStore === 'string' && avatarToStore.startsWith('/uploads/')) {
    avatarToStore = avatarToStore.replace('/uploads/', '');
  }

  db.query('SELECT avatar FROM users WHERE id = ? LIMIT 1', [userId], (err, results) => {
    if (err) {
      console.error('DB select user avatar error (avatar_path):', err);
      return res.status(500).json({ error: 'Database error' });
    }
    const oldAvatar = (results && results[0]) ? results[0].avatar : null;
    db.query('UPDATE users SET avatar = ? WHERE id = ?', [avatarToStore, userId], (err2) => {
      if (err2) {
        console.error('DB update avatar error (avatar_path):', err2);
        return res.status(500).json({ error: 'Database error' });
      }

      // try delete old upload file if applicable
      try {
        if (oldAvatar && typeof oldAvatar === 'string') {
          let filename = null;
          if (oldAvatar.startsWith('/uploads/')) filename = oldAvatar.replace('/uploads/', '');
          else if (!oldAvatar.includes('://')) {
            // If it's just a filename
            filename = oldAvatar;
          } else {
            try {
              const url = new URL(oldAvatar);
              if (url.pathname && url.pathname.startsWith('/uploads/')) filename = url.pathname.replace('/uploads/', '');
            } catch (e) {}
          }
          if (filename) {
            const fullPath = path.join(uploadsDir, filename);
            fs.unlink(fullPath, (fsErr) => {
              if (fsErr) console.error('Failed to delete old avatar file (avatar_path):', fsErr);
              else console.log('Deleted old avatar file (avatar_path):', fullPath);
            });
          }
        }
      } catch (e) { console.error('Error deleting old avatar (avatar_path):', e); }

      return res.json({ success: true, avatar: avatarToStore });
    });
  });
});

// Comments endpoints

// Get comments for a post, including nested replies
app.get('/comments', (req, res) => {
  const postId = req.query.post_id;
  if (!postId) return res.status(400).json({ error: 'Missing post_id' });

  const sql = `
    SELECT c.*, u.name as user_name, u.avatar as user_avatar,
           pu.name as parent_user_name
    FROM comments c
    LEFT JOIN users u ON c.user_id = u.id
    LEFT JOIN comments pc ON c.parent_comment_id = pc.id
    LEFT JOIN users pu ON pc.user_id = pu.id
    WHERE c.post_id = ?
    ORDER BY c.created_at ASC
  `;
  db.query(sql, [postId], (err, results) => {
    if (err) {
      console.error('DB select comments error:', err);
      return res.status(500).json({ error: 'Database error' });
    }

    // Build nested structure
    const commentMap = {};
    const topLevel = [];
    results.forEach(row => {
      const comment = {
        id: row.id,
        post_id: row.post_id,
        user_id: row.user_id,
        parent_comment_id: row.parent_comment_id,
        content: row.content,
        created_at: row.created_at,
        user_name: row.user_name,
        user_avatar: row.user_avatar,
        replies: []
      };
      commentMap[row.id] = comment;
      if (row.parent_comment_id) {
        if (commentMap[row.parent_comment_id]) {
          commentMap[row.parent_comment_id].replies.push(comment);
        }
      } else {
        topLevel.push(comment);
      }
    });

    res.json(topLevel);
  });
});

// Post a new comment
app.post('/comments', (req, res) => {
  const { post_id, user_id, parent_comment_id, content } = req.body;
  if (!post_id || !user_id || !content) {
    return res.status(400).json({ error: 'Missing post_id, user_id, or content' });
  }

  const sql = 'INSERT INTO comments (post_id, user_id, parent_comment_id, content) VALUES (?, ?, ?, ?)';
  db.query(sql, [post_id, user_id, parent_comment_id || null, content], async (err, result) => {
    if (err) {
      console.error('DB insert comment error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    const actorName = await getUserNameById(user_id);
    const post = await getPostSummary(post_id);
    if (post && Number(post.user_id) !== Number(user_id)) {
      const subject = [post.restaurant_name, post.food_name].filter(Boolean).join(' - ');
      await createNotification({
        userId: post.user_id,
        actorUserId: user_id,
        postId: post_id,
        commentId: result.insertId,
        type: 'post_commented',
        message: actorName
          ? `${actorName} đã bình luận về bài viết của bạn${subject ? ` về ${subject}` : ''}`
          : 'Có người đã bình luận về bài viết của bạn',
      });
    }
    await notifyTaggedUsers({
      content,
      actorUserId: user_id,
      postId: post_id,
      commentId: result.insertId,
    });
    res.status(201).json({ id: result.insertId });
  });
});

// Delete a comment (only by owner)
app.delete('/comments/:id', (req, res) => {
  const id = req.params.id;
  const userId = req.query.user_id;
  if (!userId) return res.status(400).json({ error: 'Missing user_id' });

  db.query('DELETE FROM comments WHERE id = ? AND user_id = ?', [id, userId], (err, result) => {
    if (err) {
      console.error('DB delete comment error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    if (result.affectedRows === 0) {
      return res.status(404).json({ error: 'Comment not found or not owned by user' });
    }
    res.json({ success: true });
  });
});

app.get('/notifications', (req, res) => {
  const userId = req.query.user_id || req.get('x-user-id');
  if (!userId) return res.status(400).json({ error: 'Missing user_id' });

  const sql = `
    SELECT n.*, u.name AS actor_name, u.avatar AS actor_avatar
    FROM notifications n
    LEFT JOIN users u ON n.actor_user_id = u.id
    WHERE n.user_id = ?
    ORDER BY n.created_at DESC, n.id DESC
    LIMIT 100
  `;
  db.query(sql, [userId], (err, results) => {
    if (err) {
      console.error('DB select notifications error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    res.json(results || []);
  });
});

app.get('/notifications/unread_count', (req, res) => {
  const userId = req.query.user_id || req.get('x-user-id');
  if (!userId) return res.status(400).json({ error: 'Missing user_id' });
  db.query(
    'SELECT COUNT(*) AS count FROM notifications WHERE user_id = ? AND is_read = 0',
    [userId],
    (err, results) => {
      if (err) {
        console.error('DB notification unread count error:', err);
        return res.status(500).json({ error: 'Database error' });
      }
      res.json({ count: results && results[0] ? Number(results[0].count || 0) : 0 });
    }
  );
});

app.post('/notifications/read_all', (req, res) => {
  const userId = req.body.user_id || req.query.user_id || req.get('x-user-id');
  if (!userId) return res.status(400).json({ error: 'Missing user_id' });
  db.query('UPDATE notifications SET is_read = 1 WHERE user_id = ? AND is_read = 0', [userId], (err, result) => {
    if (err) {
      console.error('DB read-all notifications error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    res.json({ success: true, affected: result.affectedRows || 0 });
  });
});

app.post('/notifications/:id/read', (req, res) => {
  const userId = req.body.user_id || req.query.user_id || req.get('x-user-id');
  const id = req.params.id;
  if (!userId) return res.status(400).json({ error: 'Missing user_id' });
  db.query('UPDATE notifications SET is_read = 1 WHERE id = ? AND user_id = ?', [id, userId], (err, result) => {
    if (err) {
      console.error('DB read notification error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    res.json({ success: true, affected: result.affectedRows || 0 });
  });
});

app.post('/shares', (req, res) => {
  const { user_id, post_id } = req.body || {};
  if (!user_id || !post_id) return res.status(400).json({ error: 'Missing user_id or post_id' });

  db.query('INSERT INTO shares (user_id, post_id) VALUES (?, ?)', [user_id, post_id], async (err, result) => {
    if (err) {
      console.error('DB insert share error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    const actorName = await getUserNameById(user_id);
    const post = await getPostSummary(post_id);
    if (post && Number(post.user_id) !== Number(user_id)) {
      const subject = [post.restaurant_name, post.food_name].filter(Boolean).join(' - ');
      await createNotification({
        userId: post.user_id,
        actorUserId: user_id,
        postId: post_id,
        type: 'post_shared',
        message: actorName
          ? `${actorName} đã chia sẻ bài viết của bạn${subject ? ` về ${subject}` : ''}`
          : 'Có người đã chia sẻ bài viết của bạn',
      });
    }
    res.status(201).json({ id: result.insertId });
  });
});

// Update user info (name, dob) via JSON body
app.put('/users/:id', (req, res) => {
  const userId = req.params.id;
  console.log('PUT /users/' + userId + ' body:', req.body);
  const { name, dob } = req.body || {};
  if (!name && !dob) return res.status(400).json({ error: 'Nothing to update' });

  // Build dynamic query
  const fields = [];
  const params = [];
  if (name !== undefined) {
    fields.push('name = ?');
    params.push(name);
  }
  if (dob !== undefined) {
    // store as dob column if exists, else try date_of_birth
    fields.push('dob = ?');
    params.push(dob);
  }
  params.push(userId);

  const sql = `UPDATE users SET ${fields.join(', ')} WHERE id = ?`;
  db.query(sql, params, (err, result) => {
    if (err) {
      console.error('DB update user info error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    return res.json({ success: true });
  });
});

// Also accept POST /users/:id as fallback for environments that cannot send PUT
app.post('/users/:id', (req, res) => {
  const userId = req.params.id;
  console.log('POST /users/' + userId + ' body (fallback update):', req.body);
  const { name, dob } = req.body || {};
  if (!name && !dob) return res.status(400).json({ error: 'Nothing to update' });

  const fields = [];
  const params = [];
  if (name !== undefined) {
    fields.push('name = ?');
    params.push(name);
  }
  if (dob !== undefined) {
    fields.push('dob = ?');
    params.push(dob);
  }
  params.push(userId);

  const sql = `UPDATE users SET ${fields.join(', ')} WHERE id = ?`;
  db.query(sql, params, (err, result) => {
    if (err) {
      console.error('DB update user info error (POST fallback):', err);
      return res.status(500).json({ error: 'Database error' });
    }
    return res.json({ success: true });
  });
});

// Admin endpoints for post moderation

// Get all posts for admin (including status)
app.get('/admin/posts', (req, res) => {
  console.log('GET /admin/posts');
  const search = req.query.search;
  let query = `SELECT p.*, u.name as user_name, u.email as user_email, u.avatar as user_avatar FROM posts p LEFT JOIN users u ON p.user_id = u.id`;
  let params = [];
  if (search && search.trim()) {
    const searchTerm = '%' + search.trim() + '%';
    query += ` WHERE (p.food_name LIKE ? OR p.restaurant_name LIKE ? OR p.price LIKE ? OR u.name LIKE ?)`;
    params = [searchTerm, searchTerm, searchTerm, searchTerm];
  }
  query += ` ORDER BY p.created_at DESC`;
  db.query(query, params, (err, results) => {
    if (err) {
      console.error('DB select admin posts error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    res.json(results);
  });
});

// Admin guard for management/statistics endpoints
const requireAdmin = (req, res, next) => {
  const userId = req.get('x-user-id') || req.query.user_id;
  if (!userId) {
    return res.status(401).json({ error: 'Missing user_id' });
  }
  db.query('SELECT role FROM users WHERE id = ? LIMIT 1', [userId], (err, results) => {
    if (err) {
      console.error('DB select role error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    if (!results || results.length == 0) {
      return res.status(401).json({ error: 'Invalid user' });
    }
    const role = (results[0].role || '').toString().toLowerCase();
    if (role != 'admin') {
      return res.status(403).json({ error: 'Forbidden' });
    }
    return next();
  });
};

// Admin route to get all restaurants with aggregated sources
app.get('/admin/restaurants', requireAdmin, (req, res) => {
  console.log('GET /admin/restaurants');
  const { search, source, start_date, end_date } = req.query;
  const where = [];
  const params = [];

  if (search && String(search).trim()) {
    const q = `%${String(search).trim()}%`;
    where.push('(r.name LIKE ? OR r.address LIKE ?)');
    params.push(q, q);
  }

  if (source && String(source).trim()) {
    where.push(`EXISTS (
      SELECT 1
      FROM restaurant_sources rsf
      WHERE rsf.restaurant_id = r.id AND LOWER(rsf.source) = LOWER(?)
    )`);
    params.push(String(source).trim());
  }

  if (start_date) {
    where.push('r.created_at >= ?');
    params.push(String(start_date).trim());
  }

  if (end_date) {
    where.push('r.created_at <= ?');
    params.push(`${String(end_date).trim()} 23:59:59`);
  }

  const sql = `
    SELECT
      r.id,
      r.name,
      r.address,
      GROUP_CONCAT(DISTINCT rs.source SEPARATOR ', ') AS sources,
      MAX(rs.rating) AS rating,
      SUM(rs.total_reviews) AS total_reviews,
      r.created_at AS crawled_at
    FROM restaurants r
    LEFT JOIN restaurant_sources rs ON rs.restaurant_id = r.id
    ${where.length ? `WHERE ${where.join(' AND ')}` : ''}
    GROUP BY r.id, r.name, r.address
    ORDER BY r.created_at DESC, rating DESC, total_reviews DESC
  `;
  db.query(sql, params, (err, results) => {
    if (err) {
      console.error('DB select admin restaurants error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    res.json(results);
  });
});

// Admin route to get reviews for a restaurant
app.get('/admin/restaurants/:id/reviews', requireAdmin, (req, res) => {
  const restaurantId = Number(req.params.id);
  if (!Number.isInteger(restaurantId) || restaurantId <= 0) {
    return res.status(400).json({ error: 'Invalid restaurant id' });
  }

  const sql = `
    SELECT id, restaurant_id, reviewer_name, content, review_time
    FROM reviews
    WHERE restaurant_id = ?
    ORDER BY id DESC
    LIMIT 200
  `;

  db.query(sql, [restaurantId], (err, results) => {
    if (err) {
      // Some environments may not have the reviews table yet.
      if (err.code === 'ER_NO_SUCH_TABLE') {
        return res.json([]);
      }
      console.error('DB select restaurant reviews error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    return res.json(results || []);
  });
});

// Approve a post
app.post('/admin/posts/:id/approve', (req, res) => {
  const id = req.params.id;
  console.log('POST /admin/posts/' + id + '/approve');
  db.query('SELECT user_id, restaurant_name, food_name FROM posts WHERE id = ? LIMIT 1', [id], (preErr, preResults) => {
    if (preErr) {
      console.error('DB select post before approve error:', preErr);
      return res.status(500).json({ error: 'Database error' });
    }
    if (!preResults || preResults.length === 0) {
      return res.status(404).json({ error: 'Post not found' });
    }
    const post = preResults[0];
    db.query('UPDATE posts SET status = "approved" WHERE id = ?', [id], async (err, result) => {
      if (err) {
        console.error('DB approve post error:', err);
        return res.status(500).json({ error: 'Database error' });
      }
      if (result.affectedRows === 0) {
        return res.status(404).json({ error: 'Post not found' });
      }
      const subject = [post.restaurant_name, post.food_name].filter(Boolean).join(' - ');
      await createNotification({
        userId: post.user_id,
        postId: id,
        type: 'post_approved',
        message: `Bài viết của bạn${subject ? ` về ${subject}` : ''} đã được duyệt`,
      });
      res.json({ success: true });
    });
  });
});

// Reject a post
app.post('/admin/posts/:id/reject', (req, res) => {
  const id = req.params.id;
  console.log('POST /admin/posts/' + id + '/reject');
  db.query('SELECT user_id, restaurant_name, food_name FROM posts WHERE id = ? LIMIT 1', [id], (preErr, preResults) => {
    if (preErr) {
      console.error('DB select post before reject error:', preErr);
      return res.status(500).json({ error: 'Database error' });
    }
    if (!preResults || preResults.length === 0) {
      return res.status(404).json({ error: 'Post not found' });
    }
    const post = preResults[0];
    db.query('UPDATE posts SET status = "rejected" WHERE id = ?', [id], async (err, result) => {
      if (err) {
        console.error('DB reject post error:', err);
        return res.status(500).json({ error: 'Database error' });
      }
      if (result.affectedRows === 0) {
        return res.status(404).json({ error: 'Post not found' });
      }
      const subject = [post.restaurant_name, post.food_name].filter(Boolean).join(' - ');
      await createNotification({
        userId: post.user_id,
        postId: id,
        type: 'post_rejected',
        message: `Bài viết của bạn${subject ? ` về ${subject}` : ''} đã bị từ chối`,
      });
      res.json({ success: true });
    });
  });
});

// Admin delete post (no ownership check)
app.delete('/admin/posts/:id', (req, res) => {
  const id = req.params.id;
  console.log('DELETE /admin/posts/', id);

  // First, get the post to find image path
  db.query('SELECT image FROM posts WHERE id = ? LIMIT 1', [id], (err, results) => {
    if (err) {
      console.error('DB select post for admin delete error:', err);
      return res.status(500).json({ error: 'Database error' });
    }

    if (!results || results.length === 0) {
      return res.status(404).json({ error: 'Post not found' });
    }

    const row = results[0];
    const image = row.image;

    // First delete dependent rows in other tables (likes, comments, etc.) to satisfy FK constraints
    db.query('DELETE FROM likes WHERE post_id = ?', [id], (errLikes) => {
      if (errLikes) {
        console.error('DB delete likes error:', errLikes);
        return res.status(500).json({ error: 'Database error while deleting likes' });
      }

      // Now safe to delete the DB row
      db.query('DELETE FROM posts WHERE id = ?', [id], (err2, result2) => {
        if (err2) {
          console.error('DB delete post error:', err2);
          return res.status(500).json({ error: 'Database error' });
        }

        // If image is present and points to uploads, try to remove file
        try {
          if (image && typeof image === 'string') {
            let filename = null;
            if (image.startsWith('/uploads/')) {
              filename = image.replace('/uploads/', '');
            } else {
              // possibly absolute URL
              try {
                const url = new URL(image);
                if (url.pathname && url.pathname.startsWith('/uploads/')) {
                  filename = url.pathname.replace('/uploads/', '');
                }
              } catch (e) {
                // not a valid URL
              }
            }

            if (filename) {
              const fullPath = path.join(uploadsDir, filename);
              fs.unlink(fullPath, (fsErr) => {
                if (fsErr) {
                  console.error('Failed to delete image file:', fsErr);
                } else {
                  console.log('Deleted image file:', fullPath);
                }
              });
            }
          }
        } catch (e) {
          console.error('Error while deleting image file:', e);
        }

        return res.json({ success: true });
      });
    });
  });
});

// Stats endpoints
app.get('/stats/posts/count', (req, res) => {
  const { start_date, end_date } = req.query;
  let sql = 'SELECT COUNT(*) as count FROM posts';
  const params = [];
  if (start_date || end_date) {
    sql += ' WHERE';
    if (start_date) {
      sql += ' created_at >= ?';
      params.push(start_date);
    }
    if (end_date) {
      if (start_date) sql += ' AND';
      sql += ' created_at <= ?';
      params.push(end_date + ' 23:59:59');
    }
  }
  db.query(sql, params, (err, results) => {
    if (err) {
      console.error('DB count posts error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    res.json({ count: results[0].count });
  });
});

app.get('/stats/users/count', (req, res) => {
  const { start_date, end_date } = req.query;
  let sql = 'SELECT COUNT(*) as count FROM users';
  const params = [];
  if (start_date || end_date) {
    sql += ' WHERE';
    if (start_date) {
      sql += ' created_at >= ?';
      params.push(start_date);
    }
    if (end_date) {
      if (start_date) sql += ' AND';
      sql += ' created_at <= ?';
      params.push(end_date + ' 23:59:59');
    }
  }
  db.query(sql, params, (err, results) => {
    if (err) {
      console.error('DB count users error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    res.json({ count: results[0].count });
  });
});

app.get('/stats/likes/count', (req, res) => {
  const { start_date, end_date } = req.query;
  let sql = 'SELECT COUNT(*) as count FROM likes';
  const params = [];
  if (start_date || end_date) {
    sql += ' WHERE';
    if (start_date) {
      sql += ' created_at >= ?';
      params.push(start_date);
    }
    if (end_date) {
      if (start_date) sql += ' AND';
      sql += ' created_at <= ?';
      params.push(end_date + ' 23:59:59');
    }
  }
  db.query(sql, params, (err, results) => {
    if (err) {
      console.error('DB count likes error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    res.json({ count: results[0].count });
  });
});

app.get('/stats/shares/count', (req, res) => {
  // Assuming shares table exists, if not, return 0
  const { start_date, end_date } = req.query;
  let sql = 'SELECT COUNT(*) as count FROM shares';
  const params = [];
  if (start_date || end_date) {
    sql += ' WHERE';
    if (start_date) {
      sql += ' created_at >= ?';
      params.push(start_date);
    }
    if (end_date) {
      if (start_date) sql += ' AND';
      sql += ' created_at <= ?';
      params.push(end_date + ' 23:59:59');
    }
  }
  db.query(sql, params, (err, results) => {
    if (err) {
      console.error('DB count shares error:', err);
      // If table doesn't exist, return 0
      if (err.code === 'ER_NO_SUCH_TABLE') {
        return res.json({ count: 0 });
      }
      return res.status(500).json({ error: 'Database error' });
    }
    res.json({ count: results[0].count });
  });
});

// Helper to produce array of dates (YYYY-MM-DD) between two dates inclusive
function dateRangeArray(startDateStr, endDateStr) {
  const arr = [];
  const start = new Date(startDateStr + 'T00:00:00');
  const end = new Date(endDateStr + 'T00:00:00');
  for (let d = new Date(start); d <= end; d.setDate(d.getDate() + 1)) {
    const y = d.getFullYear();
    const m = String(d.getMonth() + 1).padStart(2, '0');
    const day = String(d.getDate()).padStart(2, '0');
    arr.push(`${y}-${m}-${day}`);
  }
  return arr;
}

// Over-time endpoints: return list of { date: 'YYYY-MM-DD', count: N }
app.get('/stats/:what/over-time', (req, res) => {
  const what = req.params.what; // posts, users, likes, shares
  const { start_date, end_date } = req.query;
  if (!start_date || !end_date) return res.status(400).json({ error: 'Missing start_date or end_date (YYYY-MM-DD)' });

  const tableMap = {
    posts: 'posts',
    users: 'users',
    likes: 'likes',
    shares: 'shares'
  };

  const table = tableMap[what];
  if (!table) return res.status(404).json({ error: 'Unknown stats type' });

  const sql = `SELECT DATE(created_at) as day, COUNT(*) as count FROM ${table} WHERE created_at >= ? AND created_at <= ? GROUP BY DATE(created_at) ORDER BY day ASC`;
  const params = [start_date, end_date + ' 23:59:59'];

  db.query(sql, params, (err, results) => {
    if (err) {
      console.error('DB over-time query error for', what, err);
      // If shares table doesn't exist, return zeros series
      if (err.code === 'ER_NO_SUCH_TABLE') {
        const dates = dateRangeArray(start_date, end_date);
        const out = dates.map(d => ({ date: d, count: 0 }));
        return res.json({ data: out });
      }
      return res.status(500).json({ error: 'Database error' });
    }

    // Build map from results
    const map = {};
    (results || []).forEach(r => {
      const key = (r.day instanceof Date) ? r.day.toISOString().split('T')[0] : (r.day || r.day);
      map[key] = Number(r.count || 0);
    });

    const dates = dateRangeArray(start_date, end_date);
    const out = dates.map(d => ({ date: d, count: map[d] || 0 }));
    res.json({ data: out });
  });
});

// Admin route to trigger crawling
try {
  const crawler = require('./crawl');
  let foodyCrawler = null;
  try {
    foodyCrawler = require('./crawl_foody');
  } catch (foodyErr) {
    console.warn('foody crawl helper not available:', foodyErr && foodyErr.message);
  }

  app.post('/admin/crawl', requireAdmin, async (req, res) => {
    const { queries, options } = req.body || {};
    if (!Array.isArray(queries) || queries.length === 0) {
      return res.status(400).json({ error: 'Missing queries array' });
    }

    try {
      const normalizedOptions = options || {};
      const targetSource = String(normalizedOptions.source || 'all').toLowerCase();
      const progress = [];

      if (targetSource === 'all' || targetSource === 'google') {
        const googleProgress = await crawler.runCrawl(queries, normalizedOptions);
        progress.push(...googleProgress);
      }

      if ((targetSource === 'all' || targetSource === 'foody') && foodyCrawler && typeof foodyCrawler.runCrawl === 'function') {
        const foodyProgress = await foodyCrawler.runCrawl(queries, normalizedOptions);
        progress.push(...foodyProgress);
      }

      return res.json({ success: true, progress });
    } catch (e) {
      console.error('Admin crawl error:', e);
      return res.status(500).json({ error: 'Crawl failed', message: e && e.message });
    }
  });
} catch (e) {
  console.warn('crawl helper not available:', e && e.message);
}

const { createChatbotEngine } = require('./chatbot_engine');
const OpenAI = require('openai');
const openai = process.env.OPENAI_API_KEY
  ? new OpenAI({ apiKey: process.env.OPENAI_API_KEY })
  : null;
if (!openai) {
  console.warn('OPENAI_API_KEY is not configured; chatbot will use local fallback responses.');
}
const chatbotEngine = createChatbotEngine({
  db,
  openai,
  model: process.env.OPENAI_MODEL || 'gpt-4o-mini'
});

// Chatbot endpoint
app.get('/chatbot/search', async (req, res) => {
  const q = req.query.q;
  process.stdout.write('Chatbot endpoint called with q: ' + q + '\n');
  if (!q) return res.json({ response: 'Bạn muốn ăn gì hôm nay? Hãy cho mình biết món, khu vực hoặc ngân sách nhé.' });
  if (!q) return res.json({ response: 'Bạn muốn ăn gì? Hãy hỏi tôi về quán ăn ngon! 🍜' });

  process.stdout.write('Calling search\n');
  try {
    const response = await chatbotEngine.search(q);
    res.json({ response });
  } catch (e) {
    console.error('Chatbot error:', e);
    process.stdout.write('Chatbot error: ' + e + '\n');
    return res.json({ response: 'Có lỗi xảy ra, bạn thử lại sau nhé.' });
    res.json({ response: 'Có lỗi xảy ra, thử lại sau nhé!' });
  }
});

app.listen(3000, '0.0.0.0', () => {
  console.log("Server chạy tại http://0.0.0.0:3000");
});

// Final 404 handler (log and return JSON)
app.use((req, res) => {
  console.log('Unhandled request (404):', req.method, req.originalUrl);
  res.status(404).json({ error: 'Not Found' });
});


