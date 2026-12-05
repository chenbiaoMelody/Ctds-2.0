-- ============================================================================
-- 万级目录数据集清理脚本（WBS-4.2.1 hifi §4.1 改造；与同目录 catalog-seed.sql 配对使用）
-- 占位参数：与造数脚本一致（@SPACE_BASE@ / @ROW_TOTAL@ / @PER_SPACE@——本脚本实际只用 SPACE_BASE）。
--
-- 安全边界（DB-40 兑现，两条件缺一不可）：
--   ① 【前置守卫】段内非基准行计数（非基准资源 / 非基准产品 / 孤儿产品）必须均为 0；
--      > 0 = 该段已被业务数据占用，执行器必须中止且一条删除语句都不执行（零删除）。
--   ② 【删除条件收敛到基准标记域】所有删除均同时满足"段边界 + 基准标记"
--      （dataset: data_no LIKE 'DSBENCH%' AND name LIKE '基准资源-%'；
--        data_product 及六张依赖表: product_name LIKE '基准产品-%'，经 dataset_id 回连段边界）；
--      故即使守卫被绕过，段外与段内非基准行的数据在语义上也不会命中删除条件。
--
-- 语句顺序（执行器按"首个 DELETE 之前/之后"分两批执行，见 bench-db.ps1）：
--   ① 守卫三项 → ② 删前报数两项 → ③ 删除（事务内：依赖表 → 产品 → 资源）→ ④ 删后核验三项。
--   删除顺序：product_embedding / product_favorite / product_subscription /
--    product_interaction_log / product_action_log / dataset_action_log（按 dataset_id 回连段边界）
--    → data_product → dataset。先报数、后删除、删后核验 0 行。
--   事务：START TRANSACTION … COMMIT 包住整个删除批（WBS-4.2.1 hifi V1.1 §4.1）；
--   任一条失败 → mysql 客户端立即退出、整批回滚，执行器 exit 1（不存在"删了一半"）。
--
-- 执行通道：`docker exec -i <MySQL 容器> mysql`（本机无 mysql 客户端；口令只经 MYSQL_PWD 环境变量，
--   零命令行明文）；执行器 = 同目录 bench-db.ps1（-Command cleanup）。也可用 mysql 客户端直连，
--   但守卫强制力只在执行器侧（SQL 本身无法中止后续语句）。
-- 提醒：演示库 ctds_catalog 本卡零执行（WBS-3.3.7 Q3-A / WBS-4.2.1 Q2-B 禁止项）；
--   基准段（默认 990001~990004）为目录基准专用保留段。
-- ============================================================================

-- ① 守卫：段内非基准行计数（三项均必须为 0；执行器读到 > 0 即中止）
SELECT COUNT(*) AS non_benchmark_datasets FROM dataset
WHERE space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND (data_no NOT LIKE 'DSBENCH%' OR name NOT LIKE '基准资源-%');

SELECT COUNT(*) AS non_benchmark_products FROM data_product p
JOIN dataset d ON p.dataset_id = d.id
WHERE d.space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND p.product_name NOT LIKE '基准产品-%';

-- 孤儿产品（hifi V1.1 §4.1-c）：bench 库为专用库，dataset_id 悬空或产品名为空的行
-- 既不会进段内统计、也不会命中标记域删除条件，必须先于删除暴露出来（历史事故 total=10001 的根因）
SELECT COUNT(*) AS orphan_products FROM data_product p
LEFT JOIN dataset d ON p.dataset_id = d.id
WHERE p.dataset_id IS NULL OR p.product_name IS NULL OR d.id IS NULL;

-- ② 删前报数（仅基准标记域 + 段边界；两行 = 将被删除的规模，执行人留存核对）
SELECT COUNT(*) AS benchmark_datasets_before FROM dataset
WHERE space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND data_no LIKE 'DSBENCH%' AND name LIKE '基准资源-%';

SELECT COUNT(*) AS benchmark_products_before FROM data_product p
JOIN dataset d ON p.dataset_id = d.id
WHERE d.space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND p.product_name LIKE '基准产品-%';

-- ③ 删除（事务内；依赖表先行 → 产品 → 资源；标记域 + 段边界双条件）
START TRANSACTION;

DELETE e FROM product_embedding e
JOIN data_product p ON e.product_id = p.id
JOIN dataset d ON p.dataset_id = d.id
WHERE d.space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND p.product_name LIKE '基准产品-%';

DELETE f FROM product_favorite f
JOIN data_product p ON f.product_id = p.id
JOIN dataset d ON p.dataset_id = d.id
WHERE d.space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND p.product_name LIKE '基准产品-%';

DELETE s FROM product_subscription s
JOIN data_product p ON s.product_id = p.id
JOIN dataset d ON p.dataset_id = d.id
WHERE d.space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND p.product_name LIKE '基准产品-%';

DELETE l FROM product_interaction_log l
JOIN data_product p ON l.product_id = p.id
JOIN dataset d ON p.dataset_id = d.id
WHERE d.space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND p.product_name LIKE '基准产品-%';

DELETE a FROM product_action_log a
JOIN data_product p ON a.product_id = p.id
JOIN dataset d ON p.dataset_id = d.id
WHERE d.space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND p.product_name LIKE '基准产品-%';

-- 资源动作留痕（WBS-4.2.1 §4.1"依赖表覆盖"）：按 dataset_id 回连段边界，随资源一并清理
DELETE al FROM dataset_action_log al
JOIN dataset d ON al.dataset_id = d.id
WHERE d.space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND d.data_no LIKE 'DSBENCH%' AND d.name LIKE '基准资源-%';

DELETE p FROM data_product p
JOIN dataset d ON p.dataset_id = d.id
WHERE d.space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND p.product_name LIKE '基准产品-%';

DELETE FROM dataset
WHERE space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND data_no LIKE 'DSBENCH%' AND name LIKE '基准资源-%';

COMMIT;

-- ④ 删后核验（三行均必须为 0；非 0 = 清理未完成，执行器 exit 4，禁止收工）
SELECT COUNT(*) AS remaining_datasets_must_be_zero FROM dataset
WHERE space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3;

SELECT COUNT(*) AS remaining_products_must_be_zero FROM data_product p
JOIN dataset d ON p.dataset_id = d.id
WHERE d.space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3;

-- 孤儿复核（hifi V1.1 §4.1-④）：删后仍存在 dataset_id 悬空 / 产品名为空的行即未清理干净
SELECT COUNT(*) AS remaining_orphan_products_must_be_zero FROM data_product p
LEFT JOIN dataset d ON p.dataset_id = d.id
WHERE p.dataset_id IS NULL OR p.product_name IS NULL OR d.id IS NULL;
