\set ON_ERROR_STOP on
UPDATE memory_concepts SET concept='diet_vegetarian' WHERE phrase IN ('素食','蔬菜','豆腐');
UPDATE memory_concepts SET concept='diet_meat' WHERE phrase IN ('吃肉','鸡胸肉');
