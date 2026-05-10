const { buildPrompt, buildFallbackResponse } = require('./chatbot_engine');

const query = process.argv.slice(2).join(' ') || 'quán bún cá ngon ở Hà Nội';
const sampleData = {
  restaurants: [
    { name: 'Quán Bún Cá Bà Lẽ 2', rating: 4.4, total_reviews: 120, address: 'Khương Đình, Thanh Xuân, Hà Nội' },
    { name: 'Bún Cá Lâm', rating: 4.2, total_reviews: 80, address: 'Cầu Giấy, Hà Nội' }
  ],
  posts: [
    { restaurant_name: 'Bún Cá Lâm', food_name: 'Bún cá', rating: 4, address: 'Cầu Giấy, Hà Nội' }
  ],
  reviews: [
    { reviewer_name: 'Huy', content: 'Nước dùng đậm đà, cá rán giòn, phục vụ nhanh.' }
  ]
};

const prompt = buildPrompt(query, sampleData);
console.log('=== SYSTEM ===');
console.log(prompt.system);
console.log('\n=== USER ===');
console.log(prompt.user);
console.log('\n=== FALLBACK ===');
console.log(buildFallbackResponse(query, sampleData));

