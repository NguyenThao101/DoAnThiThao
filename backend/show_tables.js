const mysql = require('mysql2');

const db = mysql.createConnection({
  host: 'localhost',
  user: 'root',
  password: '101203',
  database: 'do_an'
});

db.connect();

// Show tables
db.query('SHOW TABLES', (err, res) => {
  if (err) {
    console.error('Error:', err);
  } else {
    console.log('Tables in database:');
    res.forEach(row => {
      console.log(Object.values(row)[0]);
    });
  }
  db.end();
});
