const DEFAULT_MODEL = 'gpt-4o-mini';

const FOOD_HINTS = [
  'pho', 'phở', 'bun', 'bún', 'com', 'cơm', 'banh mi', 'bánh mì',
  'lau', 'lẩu', 'nuong', 'nướng', 'ga', 'gà', 'bo', 'bò', 'hai san',
  'hải sản', 'tra sua', 'trà sữa', 'cafe', 'cà phê', 'an vat', 'ăn vặt'
];

const LOCATION_MARKERS = ['ở', 'o', 'tại', 'gan', 'gần', 'khu', 'quan', 'quận', 'phuong', 'phường'];

function removeVietnameseMarks(input) {
  return String(input || '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/đ/g, 'd')
    .replace(/Đ/g, 'D');
}

function normalizeQuery(raw) {
  return String(raw || '')
    .replace(/\s+/g, ' ')
    .trim();
}

function toSearchable(input) {
  return removeVietnameseMarks(input).toLowerCase();
}

function formatNumber(value) {
  if (value === null || value === undefined || value === '') return '';
  const n = Number(value);
  if (Number.isNaN(n)) return String(value);
  return n.toLocaleString('vi-VN');
}

function safeQuery(db, sql, params) {
  return new Promise((resolve, reject) => {
    db.query(sql, params, (err, results) => {
      if (err) {
        if (err.code === 'ER_NO_SUCH_TABLE' || err.code === 'ER_BAD_FIELD_ERROR') {
          return resolve([]);
        }
        return reject(err);
      }
      return resolve(results || []);
    });
  });
}

function detectBudget(query) {
  const q = toSearchable(query);
  const exact = q.match(/(\d{2,4})\s*(k|nghin|ngan|000|vnd|dong)/);
  if (exact) {
    const raw = Number(exact[1]);
    const amount = exact[2] === '000' ? raw * 1000 : raw * 1000;
    return { raw: exact[0], max: amount };
  }
  if (/(re|binh dan|sinh vien|it tien)/.test(q)) return { raw: 'bình dân', max: 70000 };
  if (/(cao cap|sang|fine dining)/.test(q)) return { raw: 'cao cấp', min: 250000 };
  return {};
}

function parseQuery(raw) {
  const query = normalizeQuery(raw);
  const q = toSearchable(query);
  const budget = detectBudget(query);
  const preferences = [];

  if (/(cay|spicy)/.test(q)) preferences.push('cay');
  if (/(khong cay|ít cay|it cay)/.test(q)) preferences.push('ít cay');
  if (/(chay|vegan|vegetarian)/.test(q)) preferences.push('món chay');
  if (/(ngot|beo|kem)/.test(q)) preferences.push('đồ ngọt/béo');
  if (/(healthy|eat clean|ít calo|it calo)/.test(q)) preferences.push('healthy');
  if (/(di an toi|an toi|dinner)/.test(q)) preferences.push('ăn tối');
  if (/(an trua|lunch)/.test(q)) preferences.push('ăn trưa');

  const markerPattern = new RegExp(`\\s+(${LOCATION_MARKERS.join('|')})\\s+`, 'i');
  const parts = q.split(markerPattern);
  let food = '';
  let location = '';

  if (parts.length >= 3) {
    food = parts[0].replace(/^(goi y|gợi ý|tim|tìm|quan|quán|mon|món)\s+/, '').trim();
    location = parts.slice(2).join(' ').trim();
  } else {
    const matchedFood = FOOD_HINTS.find((hint) => q.includes(hint));
    food = matchedFood || q;
  }

  food = food
    .replace(/^(goi y|gợi ý|tim|tìm|cho toi|cho tôi|nen an|nên ăn|quan|quán|mon|món)\s+/, '')
    .replace(/\s+(ngon|tot|tốt|review|danh gia|đánh giá|o dau|ở đâu).*$/, '')
    .trim();

  return {
    intent: detectIntent(query),
    entities: {
      food,
      location,
      budget,
      preferences
    }
  };
}

function detectIntent(query) {
  const q = toSearchable(query);
  if (/^(hi|hello|hey|chao|xin chao)\b/.test(q)) return 'greet';
  if (/(cam on|thanks|thank you)/.test(q)) return 'thanks';
  if (/(ban la ai|bot lam gi|co the lam gi)/.test(q)) return 'about_bot';
  return 'recommend';
}

async function parseIntentAndEntities(openai, model, query) {
  const fallback = parseQuery(query);
  if (!openai) return fallback;

  const instructions = [
    'Bạn phân tích câu hỏi tiếng Việt về ăn uống.',
    'Trả về JSON thuần, không markdown.',
    'intent chỉ dùng một trong: recommend, greet, thanks, about_bot, ask_info.',
    'entities gồm food, location, budget, preferences, occasion.',
    'Nếu thiếu thông tin thì dùng chuỗi rỗng hoặc mảng rỗng.'
  ].join(' ');

  try {
    const response = await openai.chat.completions.create({
      model: model || DEFAULT_MODEL,
      temperature: 0,
      max_tokens: 220,
      response_format: { type: 'json_object' },
      messages: [
        { role: 'system', content: instructions },
        { role: 'user', content: `Câu hỏi: ${normalizeQuery(query)}` }
      ]
    });

    const text = response.choices?.[0]?.message?.content;
    if (!text) return fallback;
    const parsed = JSON.parse(text);
    return {
      intent: parsed.intent || fallback.intent,
      entities: {
        ...fallback.entities,
        ...(parsed.entities || {})
      }
    };
  } catch (err) {
    return fallback;
  }
}

function buildLikePattern(value) {
  const clean = normalizeQuery(value);
  if (!clean) return null;
  return `%${clean}%`;
}

async function fetchChatbotData(db, entities) {
  const food = normalizeQuery(entities.food);
  const location = normalizeQuery(entities.location);
  const foodLike = buildLikePattern(food);
  const locationLike = buildLikePattern(location);

  const restaurantWhere = [];
  const restaurantParams = [];

  if (foodLike) {
    restaurantWhere.push('(r.name LIKE ? OR r.address LIKE ?)');
    restaurantParams.push(foodLike, foodLike);
  }
  if (locationLike) {
    restaurantWhere.push('(r.address LIKE ? OR r.name LIKE ?)');
    restaurantParams.push(locationLike, locationLike);
  }

  const restaurantSql = `
    SELECT
      r.id,
      r.name,
      r.address,
      r.google_map_url,
      r.latitude,
      r.longitude,
      COALESCE(MAX(rs.rating), 0) AS rating,
      COALESCE(SUM(rs.total_reviews), 0) AS total_reviews
    FROM restaurants r
    LEFT JOIN restaurant_sources rs ON rs.restaurant_id = r.id
    ${restaurantWhere.length ? `WHERE ${restaurantWhere.join(' AND ')}` : ''}
    GROUP BY r.id
    ORDER BY rating DESC, total_reviews DESC
    LIMIT 12
  `;

  const restaurants = await safeQuery(db, restaurantSql, restaurantParams);

  const postWhere = ["p.status = 'approved'"];
  const postParams = [];
  if (foodLike) {
    postWhere.push('(p.food_name LIKE ? OR p.restaurant_name LIKE ? OR p.content LIKE ?)');
    postParams.push(foodLike, foodLike, foodLike);
  }
  if (locationLike) {
    postWhere.push('(p.address LIKE ? OR p.restaurant_name LIKE ?)');
    postParams.push(locationLike, locationLike);
  }

  const postSql = `
    SELECT
      p.id,
      p.restaurant_name,
      p.food_name,
      p.rating,
      p.price,
      p.address,
      p.content,
      p.created_at
    FROM posts p
    WHERE ${postWhere.join(' AND ')}
    ORDER BY p.rating DESC, p.created_at DESC
    LIMIT 12
  `;
  const posts = await safeQuery(db, postSql, postParams);

  let reviews = [];
  if (restaurants.length > 0) {
    reviews = await safeQuery(
      db,
      'SELECT reviewer_name, content, review_time FROM reviews WHERE restaurant_id = ? ORDER BY id DESC LIMIT 4',
      [restaurants[0].id]
    );
  }

  return { restaurants, posts, reviews };
}

function scoreItem(text, entities) {
  const searchable = toSearchable(text);
  let score = 0;
  const food = toSearchable(entities.food || '');
  const location = toSearchable(entities.location || '');
  const preferences = Array.isArray(entities.preferences) ? entities.preferences : [];

  if (food && searchable.includes(food)) score += 4;
  if (location && searchable.includes(location)) score += 3;
  for (const pref of preferences) {
    if (pref && searchable.includes(toSearchable(pref))) score += 1;
  }
  return score;
}

function rankData(data, entities) {
  data.restaurants = (data.restaurants || []).map((r) => ({
    ...r,
    score: scoreItem(`${r.name || ''} ${r.address || ''}`, entities)
  })).sort((a, b) => {
    return (b.score - a.score)
      || (Number(b.rating || 0) - Number(a.rating || 0))
      || (Number(b.total_reviews || 0) - Number(a.total_reviews || 0));
  });

  data.posts = (data.posts || []).map((p) => ({
    ...p,
    score: scoreItem(`${p.restaurant_name || ''} ${p.food_name || ''} ${p.address || ''} ${p.content || ''}`, entities)
  })).sort((a, b) => {
    return (b.score - a.score)
      || (Number(b.rating || 0) - Number(a.rating || 0));
  });
}

function buildRestaurantLines(restaurants) {
  return restaurants.slice(0, 6).map((r, idx) => {
    const rating = Number(r.rating || 0) > 0 ? `${Number(r.rating).toFixed(1)}/5` : 'chưa có rating';
    const reviews = Number(r.total_reviews || 0) > 0 ? `${formatNumber(r.total_reviews)} đánh giá` : 'chưa có đánh giá';
    const address = r.address ? ` - ${r.address}` : '';
    return `${idx + 1}. ${r.name} (${rating}, ${reviews})${address}`;
  });
}

function buildPostLines(posts) {
  return posts.slice(0, 6).map((p, idx) => {
    const rating = Number(p.rating || 0) > 0 ? `${Number(p.rating).toFixed(1)}/5` : 'chưa có rating';
    const food = p.food_name ? ` - ${p.food_name}` : '';
    const price = p.price ? `, giá: ${p.price}` : '';
    const address = p.address ? ` - ${p.address}` : '';
    return `${idx + 1}. ${p.restaurant_name}${food} (${rating}${price})${address}`;
  });
}

function buildReviewLines(reviews) {
  return reviews.slice(0, 4).map((r) => {
    const author = r.reviewer_name || 'Ẩn danh';
    const content = String(r.content || '').replace(/\s+/g, ' ').slice(0, 180);
    return `- ${author}: ${content}`;
  });
}

function buildFallbackResponse(query, data, entities) {
  const q = normalizeQuery(query);
  if (!q || q.length < 2) {
    return 'Bạn muốn ăn gì hôm nay? Hãy nói món, khu vực, ngân sách hoặc khẩu vị để mình gợi ý chính xác hơn.';
  }

  if (data.restaurants?.length) {
    return [
      `Mình tìm thấy vài quán hợp với yêu cầu của bạn:`,
      ...buildRestaurantLines(data.restaurants),
      '',
      'Gợi ý nhanh: ưu tiên quán có rating cao và nhiều đánh giá; nếu đi giờ cao điểm thì nên gọi trước hoặc kiểm tra bản đồ.'
    ].join('\n');
  }

  if (data.posts?.length) {
    return [
      'Mình chưa thấy dữ liệu nhà hàng crawl phù hợp, nhưng có bài review từ người dùng:',
      ...buildPostLines(data.posts)
    ].join('\n');
  }

  const food = entities.food || 'món bạn thích';
  const location = entities.location ? ` ở ${entities.location}` : '';
  return `Mình chưa có dữ liệu khớp hoàn toàn cho ${food}${location}. Bạn có thể nói thêm ngân sách, khẩu vị, hoặc khu vực gần hơn để mình lọc tiếp.`;
}

function buildRecommendationPrompt(query, data, entities) {
  const restaurantLines = data.restaurants?.length
    ? buildRestaurantLines(data.restaurants).join('\n')
    : 'Không có nhà hàng phù hợp trong cơ sở dữ liệu.';
  const postLines = data.posts?.length
    ? buildPostLines(data.posts).join('\n')
    : 'Không có bài review người dùng liên quan.';
  const reviewLines = data.reviews?.length
    ? buildReviewLines(data.reviews).join('\n')
    : 'Không có review chi tiết gần đây.';

  const system = [
    'Bạn là trợ lý gợi ý món ăn và quán ăn cho app Food review tại Việt Nam.',
    'Mục tiêu: gợi ý thực tế, ngắn gọn, đúng nhu cầu, ưu tiên dữ liệu trong CONTEXT.',
    'Luôn nêu lý do chọn quán/món: rating, số review, địa chỉ, món phù hợp, ngân sách hoặc khẩu vị nếu có.',
    'Nếu dữ liệu ít, nói rõ là dữ liệu app còn ít rồi đưa gợi ý chung an toàn.',
    'Không bịa số rating, địa chỉ hoặc review ngoài CONTEXT.',
    'Trả lời bằng tiếng Việt tự nhiên, tối đa 5 gợi ý, có câu hỏi tiếp theo nếu thiếu khu vực/ngân sách.'
  ].join(' ');

  const user = [
    `USER_QUERY: ${normalizeQuery(query)}`,
    `EXTRACTED_ENTITIES: ${JSON.stringify(entities)}`,
    'CONTEXT:',
    '--- Restaurants ---',
    restaurantLines,
    '--- User posts ---',
    postLines,
    '--- Recent reviews ---',
    reviewLines
  ].join('\n');

  return { system, user };
}

function buildPrompt(query, data) {
  return buildRecommendationPrompt(query, data, parseQuery(query).entities);
}

function buildGeneralPrompt(query, entities) {
  const system = [
    'Bạn là trợ lý gợi ý món ăn cho người dùng Việt Nam.',
    'Gợi ý món/quán theo khẩu vị, ngân sách, thời điểm và khu vực nếu người dùng cung cấp.',
    'Không khẳng định có quán cụ thể nếu không có dữ liệu.',
    'Nếu thiếu thông tin, hỏi thêm 1 câu ngắn.'
  ].join(' ');
  return {
    system,
    user: `USER_QUERY: ${normalizeQuery(query)}\nEXTRACTED_ENTITIES: ${JSON.stringify(entities)}`
  };
}

async function createCompletion(openai, model, prompt, options = {}) {
  if (!openai) return null;

  if (openai.responses?.create) {
    const response = await openai.responses.create({
      model: model || DEFAULT_MODEL,
      instructions: prompt.system,
      input: prompt.user,
      temperature: options.temperature ?? 0.35,
      max_output_tokens: options.maxTokens ?? 520
    });
    return response.output_text ? String(response.output_text).trim() : null;
  }

  const response = await openai.chat.completions.create({
    model: model || DEFAULT_MODEL,
    temperature: options.temperature ?? 0.35,
    max_tokens: options.maxTokens ?? 520,
    messages: [
      { role: 'system', content: prompt.system },
      { role: 'user', content: prompt.user }
    ]
  });
  return response.choices?.[0]?.message?.content?.trim() || null;
}

function cannedResponse(intent) {
  if (intent === 'greet') {
    return 'Chào bạn! Hôm nay bạn muốn ăn gì, ở khu vực nào, ngân sách khoảng bao nhiêu?';
  }
  if (intent === 'thanks') {
    return 'Không có gì. Khi nào bí món cứ hỏi mình, mình gợi ý tiếp.';
  }
  if (intent === 'about_bot') {
    return 'Mình là chatbot gợi ý món ăn/quán ăn của Food review. Mình dùng dữ liệu bài viết, nhà hàng đã crawl và OpenAI để đề xuất theo món, khu vực, khẩu vị và ngân sách.';
  }
  return null;
}

function createChatbotEngine({ db, openai = null, model, logger }) {
  const log = logger || console;
  const selectedModel = model || DEFAULT_MODEL;
  const debug = process.env.CHATBOT_DEBUG === '1';

  async function search(query) {
    if (!db) throw new Error('Missing db');

    const parsed = await parseIntentAndEntities(openai, selectedModel, query);
    const direct = cannedResponse(parsed.intent);
    if (direct) return direct;

    const data = await fetchChatbotData(db, parsed.entities || {});
    rankData(data, parsed.entities || {});

    if (debug) {
      log.log('[chatbot]', {
        query,
        model: selectedModel,
        openai: Boolean(openai),
        entities: parsed.entities,
        restaurants: data.restaurants?.length || 0,
        posts: data.posts?.length || 0,
        reviews: data.reviews?.length || 0
      });
    }

    const hasData = Boolean(data.restaurants?.length || data.posts?.length || data.reviews?.length);
    if (openai) {
      try {
        const prompt = hasData
          ? buildRecommendationPrompt(query, data, parsed.entities || {})
          : buildGeneralPrompt(query, parsed.entities || {});
        const ai = await createCompletion(openai, selectedModel, prompt, {
          temperature: hasData ? 0.3 : 0.55,
          maxTokens: hasData ? 560 : 420
        });
        if (ai) return ai;
      } catch (err) {
        log.error('OpenAI chatbot call failed; using fallback:', err.message || err);
      }
    }

    return buildFallbackResponse(query, data, parsed.entities || {});
  }

  return {
    search,
    fetchChatbotData,
    buildFallbackResponse,
    buildRecommendationPrompt,
    parseIntentAndEntities
  };
}

module.exports = {
  createChatbotEngine,
  buildPrompt,
  buildRecommendationPrompt,
  buildFallbackResponse,
  fetchChatbotData,
  parseQuery
};
