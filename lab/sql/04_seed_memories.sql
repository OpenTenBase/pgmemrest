\set ON_ERROR_STOP on

INSERT INTO memories (user_id, memory, categories, embedding, created_at, updated_at)
SELECT 'alice', seed.memory, 'semantic', memory_embedding(seed.memory),
       now() - seed.age_days * interval '1 day',
       now() - seed.age_days * interval '1 day'
FROM (VALUES
    ('alice 是素食者，平时不吃肉，喜欢吃蔬菜和豆腐', 90),
    ('alice 喜欢看科幻电影，不喜欢惊悚片', 60)
) AS seed(memory, age_days)
WHERE NOT EXISTS (SELECT 1 FROM memories WHERE user_id = 'alice');
