#1.建資料庫 + 設定編碼
CREATE DATABASE IF NOT EXISTS olist_ecommerce
	DEFAULT CHARACTER SET utf8mb4
    DEFAULT COLLATE utf8mb4_0900_ai_ci;
USE olist_ecommerce;
SELECT DATABASE();

#2.1(隨時)清理表格
DROP TABLE IF EXISTS stg_category_translation;
DROP TABLE IF EXISTS stg_products;
DROP TABLE IF EXISTS stg_order_item;
DROP TABLE IF EXISTS stg_orders;
DROP TABLE IF EXISTS stg_customers;
DROP TABLE IF EXISTS stg_payment;

#2.2建立staging表格(照CSV欄位)
CREATE TABLE stg_customers(
	customer_id VARCHAR(40),
    customer_unique_id VARCHAR(40),
    customer_zip_code_prefix VARCHAR(20),
    customer_city VARCHAR(100),
    customer_state varchar(10)
);
CREATE TABLE stg_orders(
	order_id VARCHAR(40),
    customer_id VARCHAR(40),
    order_status VARCHAR(40),
    order_purchase_timestamp VARCHAR(40),
    order_approved_at VARCHAR(40),
    order_delivered_carrier_date VARCHAR(40),
    order_delivered_customer_date VARCHAR(40),
    order_estimated_delivered_date VARCHAR(40)
);
CREATE TABLE stg_order_items(
	order_id VARCHAR(40),
    order_item_id INT,
    product_id VARCHAR(40),
    seller_id VARCHAR(40),
    shipping_limit_date VARCHAR(40),
    price DECIMAL(10,2),
    freight_value DECIMAL(10,2)
);
CREATE TABLE stg_payments(
	order_id VARCHAR(40),
    payment_sequential INT,
    payment_type VARCHAR(40),
    payment_installment INT,
    payment_value DECIMAL(10,2)
);
CREATE TABLE stg_products(
	product_id VARCHAR(40),
    product_category_name VARCHAR(100),
    product_name_length INT,
    product_description_length INT,
    product_photo_qty INT,
    product_weight_g INT,
    product_length_cm INT,
    product_height_cm INT,
    product_width_cm INT
);
CREATE TABLE stg_category_translation(
	product_category_name VARCHAR(100),
    product_category_name_english VARCHAR(100)
);
SHOW TABLES ; #顯示所有表格

#2.3檢驗匯入數量及結果
SELECT USER(), CURRENT_USER();
SELECT COUNT(*) FROM stg_customers;
SELECT COUNT(*) FROM stg_orders;
SELECT COUNT(*) FROM stg_order_items;
SELECT COUNT(*) FROM stg_payments;
SELECT COUNT(*) FROM stg_products;
SELECT COUNT(*) FROM stg_category_translation;
SELECT * FROM stg_customers;
SELECT * FROM stg_orders;
SELECT * FROM stg_order_items;
SELECT * FROM stg_payments;
SELECT * FROM stg_products;
SELECT * FROM stg_category_translation;

#3.1建立analytics schema + 維度表dim(乾淨,可索引,可join)
CREATE DATABASE IF NOT EXISTS analytics
	DEFAULT CHARACTER SET utf8mb4
    DEFAULT COLLATE utf8mb4_0900_ai_ci;
USE analytics;

DROP TABLE IF EXISTS dim_customers;
CREATE TABLE dim_customers AS 
SELECT
	customer_id,
    customer_unique_id ,
    customer_zip_code_prefix ,
    customer_city ,
    customer_state
FROM olist_ecommerce.stg_customers;
ALTER TABLE dim_customers ADD PRIMARY KEY(customer_id);
CREATE INDEX idx_dim_customers_unique ON dim_customers(customer_unique_id);
CREATE INDEX idx_dim_customers_unique ON dim_customers(customer_state,customer_city);
SELECT * FROM dim_customers;

#3.2產品維度表(含英文類別)
USE olist_ecommerce;
DROP TABLE IF EXISTS dim_products;
CREATE TABLE dim_products AS
SELECT
    p.product_id,
    p.product_category_name,
    ct.product_category_name_english,
    p.product_name_length,
    p.product_description_length,
    p.product_photo_qty,
    p.product_weight_g,
    p.product_length_cm,
    p.product_height_cm,
    p.product_width_cm
FROM olist_ecommerce.stg_products AS p
LEFT JOIN olist_ecommerce.stg_category_translation AS ct
    ON p.product_category_name = ct.product_category_name; #葡語對照到英語
ALTER TABLE dim_products ADD PRIMARY KEY(product_id);
CREATE INDEX idx_dim_products_cat ON dim_products(product_category_name);
SELECT * FROM dim_products;

#4.1建立事實表(把時間字串轉為DATETIME)
USE olist_ecommerce;  
DROP TABLE IF EXISTS fact_orders;
CREATE TABLE fact_orders AS
SELECT
  o.order_id,    
  o.customer_id,       
  o.order_status,     
  STR_TO_DATE(
    NULLIF(REPLACE(REPLACE(o.order_purchase_timestamp,'T',' '),'Z',''), ''),
    '%Y-%m-%d %H:%i:%s'
  ) AS purchase_ts,
  STR_TO_DATE(
    NULLIF(REPLACE(REPLACE(o.order_approved_at,'T',' '),'Z',''), ''),
    '%Y-%m-%d %H:%i:%s'
  ) AS approved_ts,
  STR_TO_DATE(
    NULLIF(REPLACE(REPLACE(o.order_delivered_carrier_date,'T',' '),'Z',''), ''),
    '%Y-%m-%d %H:%i:%s'
  ) AS delivered_carrier_ts,
  STR_TO_DATE(
    NULLIF(REPLACE(REPLACE(o.order_delivered_customer_date,'T',' '),'Z',''), ''),
    '%Y-%m-%d %H:%i:%s'
  ) AS delivered_customer_ts,
  STR_TO_DATE(
    NULLIF(REPLACE(REPLACE(o.order_estimated_delivered_date,'T',' '),'Z',''), ''),
    '%Y-%m-%d %H:%i:%s'
  ) AS estimated_delivered_ts
FROM stg_orders AS o;   
ALTER TABLE fact_orders ADD PRIMARY KEY (order_id);
CREATE INDEX idx_fact_orders_customer ON fact_orders(customer_id);
CREATE INDEX idx_fact_orders_purchase ON fact_orders(purchase_ts);
SELECT * FROM fact_orders;

#4.2建立事實表(每筆訂單品項)
DROP TABLE IF EXISTS fact_order_items;
CREATE TABLE fact_order_items AS
SELECT
  order_id,    
  order_item_id,       
  product_id,    
  seller_id,
  STR_TO_DATE(
    NULLIF(REPLACE(REPLACE(shipping_limit_date,'T',' '),'Z',''), ''),
    '%Y-%m-%d %H:%i:%s') AS shipping_limit_ts,price,freight_value
FROM olist_ecommerce.stg_order_items;
ALTER TABLE fact_order_items ADD PRIMARY KEY (order_id,order_item_id);
CREATE INDEX idx_fact_items_order ON fact_order_items(order_id);
CREATE INDEX idx_fact_items_product ON fact_order_items(product_id);
SELECT * FROM fact_order_items;

#4.3建立事實表(每筆付款)
DROP TABLE IF EXISTS fact_payments;
CREATE TABLE fact_payments AS
SELECT
  order_id,  
  payment_sequential,
  payment_type,
  payment_installment,
  paymevt_value
FROM olist_ecommerce.stg_payments;
ALTER TABLE fact_payments ADD PRIMARY KEY (order_id,payment_sequential);
CREATE INDEX idx_fact_payments_order ON fact_payments(order_id);
CREATE INDEX idx_fact_payment_type ON fact_payments(payment_type);
SELECT * FROM fact_payments;

#5.建立總視圖
CREATE OR REPLACE VIEW vw_order_summary AS WITH item AS(
	SELECT
		order_id,
        SUM(price) AS items_total,
        SUM(freight_value) AS freight_total,
        SUM(price+freight_value) AS gmv
	FROM fact_order_items
    GROUP BY order_id
),
pay AS(
	SELECT
    order_id,
    SUM(paymevt_value) AS paid_value
    FROM fact_payments
    GROUP BY order_id
)
SELECT
	o.order_id,
    o.customer_id,
    o.order_status,
    o.purchase_ts,
    i.items_total,
    i.freight_total,
    i.gmv,
    p.paid_value
FROM fact_orders o
LEFT JOIN item i ON o.order_id = i.order_id
LEFT JOIN pay p ON o.order_id = p.order_id;
SELECT * FROM vw_order_summary;

#6.KPI查詢
#6.1月營收趨勢(訂單數,GMV交易總額,AOV平均訂單金額)
SELECT
	DATE_FORMAT(purchase_ts, '%Y-%m') AS ym,
    COUNT(*) AS orders,
    SUM(gmv) AS gmv,
    AVG(gmv) AS aov
FROM vw_order_summary
WHERE purchase_ts IS NOT NULL
GROUP BY ym
ORDER BY ym;

#6.2 TOP10 類別營收
SELECT
	COALESCE(ct.product_category_name_english, dp.product_category_name) AS category,
    SUM(oi.price) AS revenue
FROM fact_order_items oi
JOIN dim_products dp ON oi.product_id = dp.product_id
LEFT JOIN  stg_category_translation ct ON dp.product_category_name = ct.product_category_name
GROUP BY category
ORDER BY revenue DESC
LIMIT 10 ;

#6.3 TOP10 商品營收
SELECT
	oi.product_id,
    SUM(oi.price + oi.freight_value) AS revenue
FROM fact_order_items oi
GROUP BY oi.product_id
ORDER BY revenue DESC
LIMIT 10;

SHOW TABLES LIKE 'fact%';
SHOW TABLES LIKE 'dim%';
SHOW TABLES LIKE 'stg%';

#6.4 回購率
WITH per_customer AS (
	SELECT
		c.customer_unique_id,
        COUNT(DISTINCT o.order_id) AS order_cnt
	FROM fact_orders o
    JOIN stg_customers c ON o.customer_id = c.customer_id
    GROUP BY 1
)
SELECT
	SUM(order_cnt >= 2) AS repeat_customers,
    COUNT(*) AS total_customers,
    ROUND(100*SUM(order_cnt >= 2)/ COUNT(*), 2) AS repeat_rate_pct
FROM per_customer;

#6.5 付款方式占比
SELECT
	payment_type,
    COUNT(*) AS payments,
    SUM(paymevt_value) AS paid_value
FROM fact_payments
GROUP BY payment_type
ORDER BY paid_value DESC;