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
  AND SA.SALES_DATE >= TO_DATE(:start_date, 'YYYY-MM-DD')
  AND SA.SALES_DATE <  TO_DATE(:end_date, 'YYYY-MM-DD') + 1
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
AND SO.Occurred_at >= TRUNC(SYSDATE) - 7
AND SO.Occurred_at < TRUNC(SYSDATE)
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
AND TRUNC(SO.Occurred_at)
    BETWEEN TO_DATE(?, 'YYYYMMDD')
    AND TO_DATE(?, 'YYYYMMDD')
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
       MAX(IB.Unit_price) KEEP (
           DENSE_RANK LAST ORDER BY IB.Received_at
       ) AS Last_price
FROM INVENTORY_BATCH IB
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
/*
SELECT S.Store_name, I.Name,
       IB.Current_quantity, 
       SP.Reorder_point, -- 재주문 기준점(개수) 
       SO.AvgSpendPerDay, 
       TRUNC(SYSDATE) + -- 오늘 날짜에 더한다(며칠 후) 
       CEIL(
           GREATEST(IB.Current_quantity - SP.Reorder_point, 0) 
           / NULLIF(SO.AvgSpendPerDay, 0) -- 0으로 나누면 divisionbyzero error, null로 나누면 결과 null
       ) AS Expected_reorder_date
FROM (
    SELECT Store_id, Ingre_id, 
           SUM(Current_quantity) AS Current_quantity -- (가게 AND 재료) 현재량 
    FROM INVENTORY_BATCH
    GROUP BY Store_id, Ingre_id
) IB
JOIN STORE S ON S.Store_id = IB.Store_id
JOIN INGREDIENT I ON I.Ingre_id = IB.Ingre_id
JOIN SETS_POLICY_FOR SP ON SP.Store_id = IB.Store_id
                       AND SP.Ingre_id = IB.Ingre_id
LEFT JOIN ( -- 현재 재고는 있지만 최근 30일간 출고 기록이 없는 재료를 결과에 남김 
    SELECT B.Store_id, B.Ingre_id,
           SUM(SO.Quantity) / 30 AS AvgSpendPerDay
    FROM STOCK_OUT SO
    JOIN INVENTORY_BATCH B ON B.Batch_id = SO.Batch_id
    WHERE SO.Occurred_at >= TRUNC(SYSDATE) - 30
      AND SO.Occurred_at < TRUNC(SYSDATE)
    GROUP BY B.Store_id, B.Ingre_id
) SO ON SO.Store_id = IB.Store_id
     AND SO.Ingre_id = IB.Ingre_id
WHERE S.Store_name = ?
ORDER BY Expected_reorder_date ASC;
*/
WITH OUT_SUM AS ( 
    SELECT BATCH_ID,
           SUM(QUANTITY) AS TOTAL_OUT,
           SUM(CASE
               WHEN OCCURRED_AT >= TRUNC(SYSDATE) - 30 -- 현재로부터 30일 이내
                AND OCCURRED_AT < TRUNC(SYSDATE) -- 현재 이전 조건을 만족하면 SUM에 넘김 
               THEN QUANTITY ELSE 0 -- 범위를 벗어나면 0을 넘김
           END) AS MONTH_OUT -- 한달간 소비량 
    FROM STOCK_OUT
    GROUP BY BATCH_ID -- BATCH_ID 별로 집계
),
STOCK AS (
    SELECT IB.STORE_ID, IB.INGRE_ID,
           SUM(IB.RECEIVED_QUANTITY -- 받은 수량에서 
               - NVL(O.TOTAL_OUT, 0)) AS CURRENT_QTY, -- 판매기록이 NULL이면 0으로 바꿔서 뺌 - 현재량 
           SUM(NVL(O.MONTH_OUT, 0)) / 30 AS DAILY_QTY -- 30동안 평균 소비량 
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
           THEN TRUNC(SYSDATE) -- 현재 시간 리턴 
           ELSE TRUNC(SYSDATE) 
                + CEIL( -- 올림 
                    (B.CURRENT_QTY - P.PREORDER_POINT)
                    / NULLIF(B.DAILY_QTY, 0) -- 0으로 나누면 divisionbyzero error, null로 나누면 결과 null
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
AND TRUNC(SO.Occurred_at) = TRUNC(SYSDATE)
AND SO.Out_type = 'Usage'
GROUP BY S.Store_id, S.Store_name,
         I.Ingre_id, I.Name, I.Base_unit
ORDER BY Total_usage DESC;
------------------------------------------------------------------------
-- Query 9: 모든 가게의 1달 매출 순위 집계 및 하루 최고 매출액
------------------------------------------------------------------------
SELECT S.Store_name,
       NVL(SUM(SA.Daily_sales), 0) AS Total_sales,
       NVL(MAX(SA.Daily_sales), 0) AS Max_daily_sales
FROM STORE S
LEFT JOIN (
    SELECT Store_id, TRUNC(Sales_date) AS Sales_date,
           SUM(Sold_quantity * Sale_unit_price) AS Daily_sales
    FROM SALE
    WHERE Sales_date >= TRUNC(SYSDATE) - 30
    AND Sales_date < TRUNC(SYSDATE)
    GROUP BY Store_id, TRUNC(Sales_date)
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
-- Query 11: INSERT
------------------------------------------------------------------------
INSERT INTO ? VALUES(?, ?, ?, ?, ?, ..., ?)

------------------------------------------------------------------------
-- Query 11: UPDATE
------------------------------------------------------------------------
UPDATE 테이블명 
SET 컬럼 = 값
WHERE 조건

------------------------------------------------------------------------
-- Query 12: DELETE
------------------------------------------------------------------------
DELETE FROM 테이블명
WHERE 조건;

