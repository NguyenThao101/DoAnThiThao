const express = require("express");
const mysql = require("mysql2");
const cors = require("cors");
const multer = require('multer');
const path = require('path');
const fs = require('fs');

const app = express();

// Enable CORS for all origins and common methods/headers (including preflight)
app.use(cors({
  origin: true,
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

app.use(express.json());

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
  const publicPath = '/uploads/' + req.file.filename;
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
    console.log("Kết nối database thất bại:", err);
    return;
  } else {
    console.log("Kết nối MySQL thành công");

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
      });
    };
    ensureUsersColumns();

    // Ensure admin user exists
    const ensureAdminUser = () => {
      db.query('SELECT id FROM users WHERE email = ? LIMIT 1', ['admin@gmail.com'], (err, results) => {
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
          console.log('Admin user already exists');
        }
      });
    };
    ensureAdminUser();
  }
});

app.get("/users", (req, res) => {
  db.query("SELECT * FROM users", (err, result) => {
    if (err) {
      res.send(err);
    } else {
      res.json(result);
    }
  });
});

// Add registration endpoint
app.post('/users', (req, res) => {
  console.log('POST /users body:', req.body);
  const { name, email, password, role } = req.body;

  if (!name || !email || !password) {
    return res.status(400).json({ error: 'Missing name, email, or password' });
  }

  const userRole = role || 'user'; // default to 'user' if not provided

  const query = 'INSERT INTO users (name, email, password, role) VALUES (?, ?, ?, ?)';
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

  const query = 'SELECT id, name, email, password, avatar, role FROM users WHERE email = ? LIMIT 1';
  db.query(query, [email], (err, results) => {
    if (err) {
      console.error('DB select error:', err);
      return res.status(500).json({ success: false, error: 'Database error' });
    }

    if (!results || results.length === 0) {
      return res.status(401).json({ success: false, error: 'Invalid credentials' });
    }

    const user = results[0];
    // Note: passwords stored in plaintext in this simple example
    if (user.password === password) {
      // do not return password
      return res.json({ success: true, user: { id: user.id, name: user.name, email: user.email, avatar: user.avatar, role: user.role } });
    } else {
      return res.status(401).json({ success: false, error: 'Invalid credentials' });
    }
  });
});

// Add posts endpoints: GET /posts and POST /posts
app.get('/posts', (req, res) => {
  console.log('GET /posts');
  const search = req.query.search;
  let query = `SELECT p.*, u.name as user_name, u.email as user_email, u.avatar as user_avatar FROM posts p LEFT JOIN users u ON p.user_id = u.id`;
  let params = [];
  if (search && search.trim()) {
    const searchTerm = '%' + search.trim() + '%';
    query += ` WHERE (p.food_name LIKE ? OR p.restaurant_name LIKE ? OR p.price LIKE ? OR u.name LIKE ?) AND p.status = 'approved'`;
    params = [searchTerm, searchTerm, searchTerm, searchTerm];
  } else {
    query += ` WHERE p.status = 'approved'`;
  }
  query += ` ORDER BY p.created_at DESC`;
  db.query(query, params, (err, results) => {
    if (err) {
      console.error('DB select posts error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    res.json(results);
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

// Ensure posts.price column exists - add if missing
const ensurePostsPriceColumn = () => {
  const checkSql = `SELECT COLUMN_NAME FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = ? AND TABLE_NAME = 'posts' AND COLUMN_NAME = 'price' LIMIT 1`;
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
      console.log('posts.price column already exists');
    }
  });
};

// call after DB connect
ensurePostsPriceColumn();

app.post('/posts', (req, res) => {
  console.log('POST /posts body:', req.body);
  const { user_id, restaurant_name, food_name, rating, content, image, price } = req.body;

  if (!user_id || !restaurant_name || !food_name) {
    return res.status(400).json({ error: 'Missing required fields: user_id, restaurant_name, food_name' });
  }

  // If client sent a relative upload path like '/uploads/xxx', convert to absolute URL
  let imageToStore = image || null;
  try {
    if (imageToStore && typeof imageToStore === 'string' && imageToStore.startsWith('/')) {
      const host = req.get('host');
      const protocol = req.protocol;
      imageToStore = `${protocol}://${host}${imageToStore}`;
    }
  } catch (e) {
    console.error('Error normalizing image path:', e);
  }

  // Normalize price to string or null
  let priceToStore = null;
  try {
    if (price !== undefined && price !== null) {
      priceToStore = String(price);
    }
  } catch (e) {
    console.error('Error normalizing price:', e);
  }

  const query = 'INSERT INTO posts (user_id, restaurant_name, food_name, rating, content, image, price, status) VALUES (?, ?, ?, ?, ?, ?, ?, ?)';
  db.query(query, [user_id, restaurant_name, food_name, rating || null, content || null, imageToStore || null, priceToStore || null, 'pending'], (err, result) => {
    if (err) {
      console.error('DB insert post error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    res.status(201).json({ id: result.insertId });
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
  db.query(sql, [user_id, post_id], (err, result) => {
    if (err) {
      // duplicate error - treat as success
      if (err.code === 'ER_DUP_ENTRY') {
        return res.status(200).json({ success: true });
      }
      console.error('DB insert like error:', err);
      return res.status(500).json({ error: 'Database error' });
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

  // Build public path and absolute URL
  const publicPath = '/uploads/' + req.file.filename;
  try {
    const host = req.get('host');
    const protocol = req.protocol;
    const absoluteUrl = `${protocol}://${host}${publicPath}`;

    // First get existing avatar to delete old file if applicable
    db.query('SELECT avatar FROM users WHERE id = ? LIMIT 1', [userId], (err, results) => {
      if (err) {
        console.error('DB select user avatar error:', err);
        return res.status(500).json({ error: 'Database error' });
      }

      let oldAvatar = null;
      if (results && results[0]) oldAvatar = results[0].avatar;

      // Update DB with new avatar absolute URL
      db.query('UPDATE users SET avatar = ? WHERE id = ?', [absoluteUrl, userId], (err2, result2) => {
        if (err2) {
          console.error('DB update avatar error:', err2);
          return res.status(500).json({ error: 'Database error' });
        }

        // Attempt to remove old avatar file if it was in uploads
        try {
          if (oldAvatar && typeof oldAvatar === 'string') {
            let filename = null;
            if (oldAvatar.startsWith('/uploads/')) {
              filename = oldAvatar.replace('/uploads/', '');
            } else {
              try {
                const url = new URL(oldAvatar);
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

        return res.json({ success: true, avatar: absoluteUrl });
      });
    });
  } catch (e) {
    console.error('Error constructing avatar URL:', e);
    return res.status(500).json({ error: 'Server error' });
  }
});

// Update user avatar by providing path/url in JSON body: { path: '/uploads/xxx' }
app.post('/users/:id/avatar_path', (req, res) => {
  const userId = req.params.id;
  const p = req.body && req.body.path;
  console.log('POST /users/' + userId + '/avatar_path body:', p);
  if (!p) return res.status(400).json({ error: 'Missing path in body' });

  let avatarToStore = p;
  try {
    if (typeof avatarToStore === 'string' && avatarToStore.startsWith('/')) {
      const host = req.get('host');
      const protocol = req.protocol;
      avatarToStore = `${protocol}://${host}${avatarToStore}`;
    }
  } catch (e) {
    console.error('Error normalizing avatar path:', e);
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
          else {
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
  db.query(sql, [post_id, user_id, parent_comment_id || null, content], (err, result) => {
    if (err) {
      console.error('DB insert comment error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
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

// Approve a post
app.post('/admin/posts/:id/approve', (req, res) => {
  const id = req.params.id;
  console.log('POST /admin/posts/' + id + '/approve');
  db.query('UPDATE posts SET status = "approved" WHERE id = ?', [id], (err, result) => {
    if (err) {
      console.error('DB approve post error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    if (result.affectedRows === 0) {
      return res.status(404).json({ error: 'Post not found' });
    }
    res.json({ success: true });
  });
});

// Reject a post
app.post('/admin/posts/:id/reject', (req, res) => {
  const id = req.params.id;
  console.log('POST /admin/posts/' + id + '/reject');
  db.query('UPDATE posts SET status = "rejected" WHERE id = ?', [id], (err, result) => {
    if (err) {
      console.error('DB reject post error:', err);
      return res.status(500).json({ error: 'Database error' });
    }
    if (result.affectedRows === 0) {
      return res.status(404).json({ error: 'Post not found' });
    }
    res.json({ success: true });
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

app.listen(3000, () => {
  console.log("Server chạy tại http://localhost:3000");
});
