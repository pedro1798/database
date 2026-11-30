-- SQLite version of SQLQuery.sql, Queries 1-10 only.
-- Original parameters and filters are preserved.
-- Current date uses the server local timezone.
------------------------------------------------------------------------
-- Query 1: 재료 재고 확인(재료 이름과 가게 이름을 받아서)
------------------------------------------------------------------------
SELECT S.Store_name, I.Name,
       SUM(IB.Received_quantity)
       - COALESCE(SUM(SO.Total_quantity), 0) AS Current_quantity
FROM Inventory_batch IB
JOIN Ingredient I ON IB.Ingre_id = I.Ingre_id
JOIN Store S ON IB.Store_id = S.Store_id
LEFT JOIN (
    SELECT Batch_id, SUM(Quantity) AS Total_quantity
    FROM STOCK_OUT
    GROUP BY Batch_id
) SO ON SO.Batch_id = IB.Batch_id
WHERE S.Store_name = ?
AND I.Name = ?
GROUP BY S.Store_name, I.Name;

------------------------------------------------------------------------
-- Query 2: 어떤 가게의 메뉴별 매출 확인(가게 이름, 판매 날짜를 받아서)
------------------------------------------------------------------------
SELECT S.STORE_NAME,
       SA.RECIPE_NAME,
       SUM(SA.SOLD_QUANTITY) AS SOLD_QUANTITY,
       SUM(
           SA.SOLD_QUANTITY * SA.SALE_UNIT_PRICE
       ) AS SALES_AMOUNT
FROM SALE SA
JOIN STORE S
  ON S.STORE_ID = SA.STORE_ID
WHERE S.STORE_NAME = :store_name
  AND DATETIME(SA.SALES_DATE / 1000.0, 'unixepoch', 'localtime') >= DATE(:start_date)
  AND DATETIME(SA.SALES_DATE / 1000.0, 'unixepoch', 'localtime') <  DATE(:end_date, '+1 day')
GROUP BY S.STORE_ID, S.STORE_NAME, SA.RECIPE_NAME
ORDER BY SALES_AMOUNT DESC, SA.RECIPE_NAME;

------------------------------------------------------------------------
-- Query 3: 최근 일주일 자주 사용, 많이 사용한 재료 조회
------------------------------------------------------------------------
SELECT S.Store_name, I.Name,
       COUNT(SO.Out_id) AS Usage_count,
       SUM(SO.Quantity) AS Total_usage,
       I.Base_unit
FROM STOCK_OUT SO
JOIN INVENTORY_BATCH IB ON IB.Batch_id = SO.Batch_id
JOIN STORE S ON S.Store_id = IB.Store_id
JOIN INGREDIENT I ON I.Ingre_id = IB.Ingre_id
WHERE S.Store_name = ?
AND DATETIME(SO.Occurred_at / 1000.0, 'unixepoch', 'localtime') >= DATE('now', 'localtime', '-7 days')
AND DATETIME(SO.Occurred_at / 1000.0, 'unixepoch', 'localtime') < DATE('now', 'localtime')
AND SO.Out_type = 'USAGE'
GROUP BY S.Store_id, S.Store_name,
         I.Ingre_id, I.Name, I.Base_unit
ORDER BY Usage_count DESC;

------------------------------------------------------------------------
-- Query 4: 폐기량 조회(가게 이름과 기간을 받아서)
------------------------------------------------------------------------
SELECT S.Store_name, I.Name,
       SUM(SO.Quantity) AS Waste_quantity,
       I.Base_unit
FROM STOCK_OUT SO
JOIN INVENTORY_BATCH IB ON SO.Batch_id = IB.Batch_id
JOIN STORE S ON IB.Store_id = S.Store_id
JOIN INGREDIENT I ON IB.Ingre_id = I.Ingre_id
WHERE S.Store_name = ?
AND DATE(SO.Occurred_at / 1000.0, 'unixepoch', 'localtime')
    BETWEEN (SELECT DATE(SUBSTR(value, 1, 4) || '-' ||
                 SUBSTR(value, 5, 2) || '-' || SUBSTR(value, 7, 2))
         FROM (SELECT ? AS value))
    AND (SELECT DATE(SUBSTR(value, 1, 4) || '-' ||
                 SUBSTR(value, 5, 2) || '-' || SUBSTR(value, 7, 2))
         FROM (SELECT ? AS value))
AND SO.Out_type = 'WASTE'
GROUP BY S.Store_id, S.Store_name,
         I.Ingre_id, I.Name, I.Base_unit
ORDER BY Waste_quantity DESC;

------------------------------------------------------------------------
-- Query 5: 특정 재료의 시세 분석(어떤 공급자가 제일 싸게 파는지)
------------------------------------------------------------------------
SELECT P.Provider_name, I.Name,
       MIN(IB.Unit_price) AS Min_price,
       MAX(IB.Unit_price) AS Max_price,
       AVG(IB.Unit_price) AS Avg_price,
       MAX(CASE WHEN IB.Received_rank = 1 THEN IB.Unit_price END) AS Last_price
FROM (
    SELECT INVENTORY_BATCH.*,
           DENSE_RANK() OVER (
               PARTITION BY Provider_id, Ingre_id
               ORDER BY Received_at DESC NULLS FIRST
           ) AS Received_rank
    FROM INVENTORY_BATCH
) IB
JOIN PROVIDER P ON P.Provider_id = IB.Provider_id
JOIN INGREDIENT I ON IB.Ingre_id = I.Ingre_id
WHERE I.Name = ?
GROUP BY P.Provider_id, P.Provider_name,
         I.Ingre_id, I.Name
ORDER BY Avg_price ASC;

------------------------------------------------------------------------
-- Query 6: 어떤 가게의 모든 메뉴의 마진률((판매가-재료비)/판매가) 
------------------------------------------------------------------------
SELECT S.Store_name, R.Recipe_name, R.Price,
       SUM(IB.Avg_price * CO.Amount_per_portion) AS Ingre_price,
       (R.Price - SUM(IB.Avg_price * CO.Amount_per_portion))
       / NULLIF(R.Price, 0) * 100 AS Margin_rate
FROM RECIPE R
JOIN STORE S ON S.Store_id = R.Store_id
JOIN CONSISTS_OF CO ON CO.Recipe_name = R.Recipe_name
                   AND CO.Store_id = R.Store_id
JOIN (
    SELECT Store_id, Ingre_id,
           AVG(Unit_price) AS Avg_price
    FROM INVENTORY_BATCH
    GROUP BY Store_id, Ingre_id
) IB ON IB.Ingre_id = CO.Ingre_id
     AND IB.Store_id = R.Store_id
WHERE S.Store_name = ?
GROUP BY S.Store_id, S.Store_name,
         R.Recipe_name, R.Price
ORDER BY Margin_rate DESC;

------------------------------------------------------------------------
-- Query 7: 재료 소비 속도로 재료 소진 시점 예측
------------------------------------------------------------------------
WITH OUT_SUM AS ( 
    SELECT BATCH_ID,
           SUM(QUANTITY) AS TOTAL_OUT,
           SUM(CASE
               WHEN DATETIME(OCCURRED_AT / 1000.0, 'unixepoch', 'localtime') >= DATE('now', 'localtime', '-30 days') -- 현재로부터 30일 이내
                AND DATETIME(OCCURRED_AT / 1000.0, 'unixepoch', 'localtime') < DATE('now', 'localtime') -- 현재 이전 조건을 만족하면 SUM에 넘김 
               THEN QUANTITY ELSE 0 -- 범위를 벗어나면 0을 넘김
           END) AS MONTH_OUT -- 한달간 소비량 
    FROM STOCK_OUT
    GROUP BY BATCH_ID -- BATCH_ID 별로 집계
),
STOCK AS (
    SELECT IB.STORE_ID, IB.INGRE_ID,
           SUM(IB.RECEIVED_QUANTITY -- 받은 수량에서 
               - IFNULL(O.TOTAL_OUT, 0)) AS CURRENT_QTY, -- 판매기록이 NULL이면 0으로 바꿔서 뺌 - 현재량 
           SUM(IFNULL(O.MONTH_OUT, 0)) / 30 AS DAILY_QTY -- 30동안 평균 소비량 
    FROM INVENTORY_BATCH IB
    LEFT JOIN OUT_SUM O ON O.BATCH_ID = IB.BATCH_ID -- 현재 재고는 있지만 최근 30일간 출고 기록이 없는 재료를 결과에 남김 
    GROUP BY IB.STORE_ID, IB.INGRE_ID 
)
SELECT S.STORE_NAME, I.NAME, -- STORE S
       B.CURRENT_QTY, -- STOCK B
       P.PREORDER_POINT, -- SET_POLICY_FOR P
       B.DAILY_QTY, -- STOCK B
       CASE
           WHEN B.CURRENT_QTY <= P.PREORDER_POINT -- 현재 수량이 재주문 수량보다 적으면
           THEN DATE('now', 'localtime') -- 현재 시간 리턴 
           ELSE DATE(
               'now', 'localtime',
               '+' || CAST(CEIL(
                   (B.CURRENT_QTY - P.PREORDER_POINT)
                   / NULLIF(B.DAILY_QTY, 0)
               ) AS INTEGER) || ' days'
           )
       END AS EXPECTED_REORDER_DATE
FROM STOCK B
JOIN STORE S ON S.STORE_ID = B.STORE_ID
JOIN INGREDIENT I ON I.INGRE_ID = B.INGRE_ID
LEFT JOIN SETS_POLICY_FOR P
  ON P.STORE_ID = B.STORE_ID
 AND P.INGRE_ID = B.INGRE_ID
WHERE S.STORE_NAME = ?
ORDER BY EXPECTED_REORDER_DATE ASC NULLS LAST;

------------------------------------------------------------------------
-- Query 8:  Ingre_type별 검색(ex. 냉동제품 중 가장 많이 쓴) 
-- 요구 사항: 가게 이름, 재료 타입
------------------------------------------------------------------------
SELECT S.Store_name, I.Name,
       SUM(SO.Quantity) AS Total_usage,
       I.Base_unit
FROM INGREDIENT I
JOIN INVENTORY_BATCH IB ON IB.Ingre_id = I.Ingre_id
JOIN INGREDIENT_TYPE IT ON IT.Ingre_id = I.Ingre_id
JOIN STORE S ON S.Store_id = IB.Store_id
JOIN STOCK_OUT SO ON SO.Batch_id = IB.Batch_id
WHERE IT.Type = ?
AND S.Store_name = ?
AND DATE(SO.Occurred_at / 1000.0, 'unixepoch', 'localtime') = DATE('now', 'localtime')
AND SO.Out_type = 'USAGE'
GROUP BY S.Store_id, S.Store_name,
         I.Ingre_id, I.Name, I.Base_unit
ORDER BY Total_usage DESC;
------------------------------------------------------------------------
-- Query 9: 모든 가게의 1달 매출 순위 집계 및 하루 최고 매출액
------------------------------------------------------------------------
SELECT S.Store_name,
       IFNULL(SUM(SA.Daily_sales), 0) AS Total_sales,
       IFNULL(MAX(SA.Daily_sales), 0) AS Max_daily_sales
FROM STORE S
LEFT JOIN (
    SELECT Store_id, DATE(Sales_date / 1000.0, 'unixepoch', 'localtime') AS Sales_date,
           SUM(Sold_quantity * Sale_unit_price) AS Daily_sales
    FROM SALE
    WHERE DATETIME(Sales_date / 1000.0, 'unixepoch', 'localtime') >= DATE('now', 'localtime', '-30 days')
    AND DATETIME(Sales_date / 1000.0, 'unixepoch', 'localtime') < DATE('now', 'localtime')
    GROUP BY Store_id, DATE(Sales_date / 1000.0, 'unixepoch', 'localtime')
) SA ON S.Store_id = SA.Store_id
GROUP BY S.Store_id, S.Store_name
ORDER BY Total_sales DESC;

------------------------------------------------------------------------
-- Query 10: 어떤 재료 2개가 모두 들어가는 레시피(재료명 2개를 입력받음)
------------------------------------------------------------------------
SELECT DISTINCT Recipe_name
FROM (
    SELECT R.Recipe_name, R.Store_id
    FROM RECIPE R
    JOIN CONSISTS_OF CO ON CO.Recipe_name = R.Recipe_name
                       AND CO.Store_id = R.Store_id
    JOIN INGREDIENT I ON I.Ingre_id = CO.Ingre_id
    WHERE I.Name = ?

    INTERSECT

    SELECT R.Recipe_name, R.Store_id
    FROM RECIPE R
    JOIN CONSISTS_OF CO ON CO.Recipe_name = R.Recipe_name
                       AND CO.Store_id = R.Store_id
    JOIN INGREDIENT I ON I.Ingre_id = CO.Ingre_id
    WHERE I.Name = ?
);

------------------------------------------------------------------------
