const mysql = require('mysql2');

const db = mysql.createConnection({
  host: 'localhost',
  user: 'root',
  password: '101203',
  database: 'do_an'
});

db.connect();

// Query restaurants
db.query('SELECT * FROM restaurants LIMIT 10', (err, res) => {
  if (err) {
    console.error('Error querying restaurants:', err);
  } else {
    console.log('Restaurants data:');
    console.table(res);
  }

  // Query restaurant_sources
  db.query('SELECT * FROM restaurant_sources LIMIT 10', (err2, res2) => {
    if (err2) {
      console.error('Error querying restaurant_sources:', err2);
    } else {
      console.log('Restaurant Sources data:');
      console.table(res2);
    }

    // Query posts
    db.query('SELECT * FROM posts LIMIT 10', (err3, res3) => {
      if (err3) {
        console.error('Error querying posts:', err3);
      } else {
        console.log('Posts data:');
        console.table(res3);
      }

      // Query reviews
      db.query('SELECT * FROM reviews LIMIT 10', (err4, res4) => {
        if (err4) {
          console.error('Error querying reviews:', err4);
        } else {
          console.log('Reviews data:');
          console.table(res4);
        }

        db.end();
      });
    });
  });
});
