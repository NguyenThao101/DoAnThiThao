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

  // Check posts images
  db.query('SELECT id, image FROM posts WHERE image IS NOT NULL AND image != "" LIMIT 10', (err, res) => {
    if (err) {
      console.error('Query error:', err);
    } else {
      console.log('Posts images:');
      res.forEach(row => console.log(`ID ${row.id}: ${row.image}`));
    }

    // Check users avatars
    db.query('SELECT id, avatar FROM users WHERE avatar IS NOT NULL AND avatar != "" LIMIT 10', (err2, res2) => {
      if (err2) {
        console.error('Query error:', err2);
      } else {
        console.log('Users avatars:');
        res2.forEach(row => console.log(`ID ${row.id}: ${row.avatar}`));
      }

      db.end();
    });
  });
});
