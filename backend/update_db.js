const mysql = require('mysql2');

const db = mysql.createConnection({
  host: "localhost",
  user: "root",
  password: "101203",
  database: "do_an"
});

db.connect((err) => {
  if (err) {
    console.error('DB connect error:', err);
    return;
  }
  console.log('Connected to DB');

  // Update posts images
  db.query("UPDATE posts SET image = REPLACE(image, 'localhost:3000', '192.168.0.103:3000') WHERE image LIKE '%localhost:3000%'", (err, res) => {
    if (err) {
      console.error('Update posts error:', err);
    } else {
      console.log('Updated posts images:', res.affectedRows, 'rows');
    }

    // Update users avatars
    db.query("UPDATE users SET avatar = REPLACE(avatar, 'localhost:3000', '192.168.0.103:3000') WHERE avatar LIKE '%localhost:3000%'", (err2, res2) => {
      if (err2) {
        console.error('Update users error:', err2);
      } else {
        console.log('Updated users avatars:', res2.affectedRows, 'rows');
      }

      db.end();
    });
  });
});
