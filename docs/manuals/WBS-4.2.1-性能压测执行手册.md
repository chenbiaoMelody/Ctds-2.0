# WBS-4.2.1 性能压测执行手册（业务照着跑）

> 版本：V1.0（2026-12-05 编码段落盘；对应设计 `docs/designs/WBS-4.2.1-hifi.md` V1.0 = 编码契约）
> 适用：本机单机口径的"目录检索性能基线"复跑；**不适用于演示库与任何生产环境**
> 一句话：先开一间"专用练习房"（专用数据库 + 两份真实服务），灌 1 万条数据，逐级加压，出报告，最后"点名清理"。

---

## 0. 开工前检查（三件事）

| 项 | 怎么确认 | 不满足怎么办 |
| --- | --- | --- |
| Docker Desktop 已启动，MySQL 容器在跑 | `docker ps` 能看到 `sc-mysql`（或你自己的 MySQL 容器名）且状态 Up | 先启动 Docker Desktop / `docker start sc-mysql` |
| PowerShell 7（`pwsh`）可用 | `pwsh -v` 输出 7.x | 装 PowerShell 7（本手册所有命令都用 `pwsh`，不要用旧的 powershell 5.1） |
| 端口 18080 / 18084 空闲 | `Get-NetTCPConnection -State Listen -LocalPort 18080,18084` 无输出 | 换端口（下文的 `--server.port`），本卡不与演示端口 8080/8084 冲突 |

**安全底线（必须记住）**：本手册所有脚本的库名只认 `ctds_bench_*`。写别的库名（例如 `ctds_catalog`）时脚本会**立刻拒绝并退出（退出码 2）**，连一条连接都不会建。不要试图改成演示库——演示数据会被毁。

---

## 1. 口令怎么给（不打字、不写文件）

口令**只从环境变量读**，不许写在命令行、文档、脚本里。

```powershell
# 从已有 MySQL 容器里读出容器口令，只在当前窗口的环境变量里用（不落盘）
$env:MYSQL_PWD            = (docker exec sc-mysql printenv MYSQL_ROOT_PASSWORD)
$env:CTDS_DB_PASSWORD     = $env:MYSQL_PWD      # 两份服务用这个
$env:CTDS_BENCH_DB_PASSWORD = $env:MYSQL_PWD    # 造数/清理脚本用这个
```

缺 `CTDS_BENCH_DB_PASSWORD` 时脚本**直接退出码 2**（这是设计好的拦截，不是故障）。

---

## 2. 准备两间"专用练习房"（两个数据库）

```powershell
docker exec -e MYSQL_PWD sc-mysql mysql -uroot -e "
  CREATE DATABASE IF NOT EXISTS ctds_bench_catalog CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
  CREATE DATABASE IF NOT EXISTS ctds_bench_subject CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;"
```

建表不用手工做：服务启动时 Flyway 会自动建表（catalog 6 个迁移、subject 2 个迁移）。

---

## 3. 起两份真实服务（与演示环境完全隔离）

两个窗口各起一个，或用一个窗口后台起：

```powershell
# 主体服务（资格门的数据来源）——18080
$env:CTDS_DB_URL='jdbc:mysql://127.0.0.1:3306/ctds_bench_subject'
Start-Process java -ArgumentList '-jar','services\subject-service\target\subject-service-2.0.0-SNAPSHOT.jar','--spring.profiles.active=mysql','--server.port=18080'

# 目录服务（被压对象）——18084，并指向 bench 主体服务
$env:CTDS_DB_URL='jdbc:mysql://127.0.0.1:3306/ctds_bench_catalog'
$env:CTDS_CATALOG_SUBJECT_BASEURL='http://127.0.0.1:18080'
Start-Process java -ArgumentList '-jar','services\catalog-service\target\catalog-service-2.0.0-SNAPSHOT.jar','--spring.profiles.active=mysql','--server.port=18084'
```

等 20~40 秒后核对两条健康探针都是 200：

```powershell
curl.exe -s -o NUL -w "18080=%{http_code}`n" http://127.0.0.1:18080/actuator/health
curl.exe -s -o NUL -w "18084=%{http_code}`n" http://127.0.0.1:18084/actuator/health
```

> 如果服务起得早于建库，Flyway 会失败——先做第 2 步，再起服务。

---

## 4. 造一个"已入驻"主体（资格门必须真实通过）

目录检索要求"已入驻"。在 bench 主体库里直造 1 行（**只允许在 bench 库做**）：

```powershell
docker exec -e MYSQL_PWD sc-mysql mysql -uroot --default-character-set=utf8mb4 ctds_bench_subject -e "
INSERT INTO subject (subject_no,subject_name,uscc,subject_type,reg_address,contact_name,contact_phone,admin_account,status)
VALUES ('S20261205000999','基准压测主体','91330100BENCH00002','ENTERPRISE','基准压测地址','基准联系人','13800000000','bench-admin','ADMITTED')
ON DUPLICATE KEY UPDATE status='ADMITTED';"
```

看到这样一行就说明资格门是真的（不是桩）：

```powershell
curl.exe -s -H "X-Ctds-Subject: catalog-service" -H "X-Ctds-Roles: catalog-internal" `
  "http://127.0.0.1:18080/api/v1/subject/internal/subjects/S20261205000999/admission"
# => {"code":"0",...,"data":{"subjectNo":"S20261205000999","status":"ADMITTED"}}
```

---

## 5. 灌 1 万条数据并"体检"

```powershell
pwsh -File scripts\benchmark\bench-db.ps1 -Command seed      # 1 万资源 + 1 万产品（约 3 秒）
pwsh -File scripts\benchmark\bench-db.ps1 -Command verify    # 四项体检，任何一项不对就报失败
```

`verify` 必须看到四行 PASS：

| 断言 | 含义 | 期望 |
| --- | --- | --- |
| A1 | 段内资源行数 | 10000 |
| A2 | 段内产品行数 | 10000 |
| A3 | 含固定检索词的产品行数 | 2000 |
| A4 | 24 个类目分布的最大偏差 | ≤ 1 |

`verify` 同时把结果写成 JSON（`build-output/w421-bench/verify-<时间>.json`），报告里引用这个文件名。

---

## 6. 真链先"点一枪"，再做阶梯加压

```powershell
$h = @{ 'X-Ctds-Subject'='S20261205000999'; 'X-Ctds-Roles'='provider' }
# 全量：应 total=10000
curl.exe -s @h "http://127.0.0.1:18084/api/v1/data-products?pageNum=1&pageSize=10"
# 关键词：应 total=2000
curl.exe -s @h -G "http://127.0.0.1:18084/api/v1/data-products" --data-urlencode "keyword=基准检索关键词" --data-urlencode "pageNum=1" --data-urlencode "pageSize=10"
```

阶梯加压（5 级并发 × 每级 3 次重复，默认共约 1 分钟）：

```powershell
# 关键词腿（主压对象）
pwsh -File scripts\benchmark\load-ramp.ps1 -Roles provider

# 语义检索腿（次压对象；q 参数名是 q）
pwsh -File scripts\benchmark\load-ramp.ps1 -Path /api/v1/catalog/semantic-search `
  -Query "q=基准检索关键词&pageNum=1&pageSize=10" -Roles provider
```

**怎么读输出**：每行一次重复取样，`p50/p95/p99` 是"一半人比这快 / 95% 比这快 / 最慢的 1%"，`tps` 是每秒处理量，`err` 是错误率。最后一行 `level c=N => ...` 是该级"中位 P95 / 最差 P95"。

**脚本只出数字，不判达标**——"是否 ≤500ms"由基线报告判定，脚本里没有 500ms 硬断言（DB-145 教训）。

---

## 7. 收工清理（先"点名"再删）

```powershell
pwsh -File scripts\benchmark\bench-db.ps1 -Command cleanup
```

三种结果：

| 结果 | 含义 | 下一步 |
| --- | --- | --- |
| `OK: guard passed ... segment empty`（退出码 0） | 段内只有基准数据，已按标记域删净 | 收工 |
| `GUARD TRIPPED ... ZERO deletes performed`（退出码 3） | 段里混进了**非基准数据**（可能是别人的业务数据） | **不要删**，先查明细那几行是什么，人工处置 |
| `cleanup incomplete`（退出码 4） | 删了但没删净 | 禁止收工，查依赖表/权限 |

不删 bench 库本身（便于下次复跑）；完整重建 = 先 `cleanup` 再 `seed`。

---

## 8. 退出码速查

| 脚本 | 码 | 含义 |
| --- | --- | --- |
| `bench-db.ps1` | 0 / 1 / 2 / 3 / 4 | 成功 / 造数或体检失败 / 参数·白名单·口令通道违规 / 守卫中止（零删除）或执行通道不可用 / 删后核验非 0 或结果写盘失败 |
| `load-ramp.ps1` | 0 / 2 / 3 / 4 | 全部级跑完（不代表达标）/ 参数·路径·主机白名单违规 / 目标不可达（首个探测或预热即失败）/ 结果 JSON 写盘失败 |

---

## 9. 常见问题

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| `DbName 'ctds_catalog' rejected` | 白名单拦截（这是保护） | 用 `ctds_bench_catalog` |
| `CTDS_BENCH_DB_PASSWORD is not set` | 环境变量没给 | 见第 1 步 |
| `MySQL container 'sc-mysql' is not running` | Docker/容器没起 | `docker start sc-mysql`；容器名不同则加 `-DbContainer <名字>` |
| `Target not ready`（退出码 3） | 服务没起 / 端口不对 / 资格门不通 | 回第 3、4 步核对 |
| `seed` 报唯一键冲突 | 该库已有数据 | 先 `cleanup`（或换新的 bench 库名） |
| 中文样品名显示成乱码 | 有人用手工 `mysql -e` 造了中文数据而没带 `--default-character-set=utf8mb4` | 删掉该行重造；本手册所有命令都带该参数 |

---

## 10. 诚实边界（别把这里的结果当客户容量结论）

1. 压力是**同一台机器**发的，"客户端打不满"不等于"服务到顶"；
2. 不是 1 小时以上的长稳压测，也不是多机分布式压测；
3. 容器内串行基准（`-Dctds.bench=true` 那条 mvn 命令）与本次真链加压是**两套口径**，报告里分列，不混算；
4. 本卡不承诺门户 1000 并发、网关 2000 TPS（那是 4.2.2 / 4.2.3 各自的考题）。
