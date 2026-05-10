require('dotenv').config();
const { createChatbotEngine } = require('./chatbot_engine.js');
const mysql = require('mysql2');
const OpenAI = require('openai');
const openai = process.env.OPENAI_API_KEY ? new OpenAI({ apiKey: process.env.OPENAI_API_KEY }) : null;
const db = mysql.createConnection({
  host: 'localhost',
  user: 'root',
  password: '101203',
  database: 'do_an'
}).promise();
const engine = createChatbotEngine({ db, openai, model: process.env.OPENAI_MODEL });
(async () => {
  try {
    const result = await engine.search('quán phở ngon ở Hà Nội');
    console.log('Response:', result);
  } catch (err) {
    console.error('Error:', err);
  }
  await db.end();
})();
