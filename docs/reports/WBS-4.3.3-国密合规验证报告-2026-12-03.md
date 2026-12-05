# WBS-4.3.3 国密合规验证报告（2026-12-03）

| 项 | 内容 |
| --- | --- |
| 需求来源 | WBS `docs/C-TDS项目总体实施计划与WBS.md` 行 367（加密调用路径全覆盖审查 + 算法合规测试报告） |
| 任务卡 | `docs/tasks/WBS-4.3.3-国密合规验证-2026-12-03.md`（Q1~Q5 均采推荐 A） |
| 判定口径 | `docs/designs/WBS-4.3.3-hifi.md` **V1.0（编码契约）**；本报告只派生自该契约，不新增需求 |
| 报告性质 | 时点证据报告（非规范文件）；数字与同一 `RunId` 的脚本产物同源 |
| 审查对象 | 根 `pom.xml` 的 24 个 Maven 模块主源码集（`src/main/**/*.java`） |
| 结论分级 | 仅使用 **达标 / 有条件达标 / 未达标** 三档（不出现"基本符合""总体良好"等模糊措辞） |
| 红线声明 | 全文零真实密钥、零口令、零个人信息、零生产数据；只出现密钥编号（keyRef）、算法参数与文件行号 |

## §1 结论摘要

### 1.1 三算法结论

| 算法 | 结论 | 条件 / 原因 |
| --- | --- | --- |
| **SM2** | **有条件达标** | 已有确定性回归基准线（`ComplianceVectorTest` SM2 段 A1~A4，固定 d/k/M → 锁定公钥点与 r/s）；该锚点为**自造固定值，非 GB/T 32918 附录示例**；跨实现互操作未做（本机无 OpenSSL / Python gmssl，GAP-04） |
| **SM3** | **有条件达标** | GB/T 32905 示例 1/2 的数值经三重独立实现交叉一致后锁定；**未与标准原文逐字核对**（GAP-02）；空消息仅钉"有定义且稳定"，不宣称标准出处 |
| **SM4** | **有条件达标** | GB/T 32907 附录 A 例 1（单块）/例 2（10⁶ 迭代链）数值同上（GAP-02）；本次补齐 v1 信封回归（B1~B4），版式与总长逐字节可核 |

### 1.2 覆盖与计数

- **模块覆盖**：24 / 24，零"未判定"；判定分布 **G0=1、G1=9、G2=2、G3=12**（四项之和 = 24）。
- **调用点**：G 类符号 161 处、P 类符号 32 处，明细 CSV 数据行 **193** 行（与 §3 明细表逐行一致）。**P 类 32 处构成**（计数口径同 hifi §1.3：逐行扫描全部主源码行，import 与注释行同样计入、同行同符号去重）：`org.bouncycastle` **24**（全在 `common/crypto` 的 import 声明）+ `java.security.SecureRandom` **4**（crypto 2 / example-service 1 / kms 1，随机数源类型引用）+ `SecretKeySpec` **2** 与 `javax.crypto` **1**（`common/auth` HS256 鉴权基线，见 §4①）+ `MessageDigest.getInstance` **1**（`common/vector-store` 的 SHA-256 内部索引寻址，见 §4②）——即 32 处中**业务侧实际使用仅 4 处**（HS256 3 + SHA-256 1），其余 28 处为导入/类型引用。
- **缺口**：8 条（GAP-01~GAP-08），其中 **阻塞测评 2 条**（GAP-01 传输加密、GAP-03 KMS 明文通道），其余为证据/能力缺口或观察项。

## §2 审查方法

### 2.1 分母与扫描面

| 项 | 口径 |
| --- | --- |
| 分母来源 | 根 `pom.xml` 的 `<module>` 直接列表，**脚本运行时解析**（不硬编码模块名）；本次实测 24 个 |
| 扫描面 | `<module>/src/main/**/*.java`；排除 `target/`、`src/test/`、`node_modules/`、`.git/`、`build-output/` |
| 读取编码 | UTF-8（源码含中文注释，禁按 ANSI 读取） |
| 输出落位 | 仅 `build-output/compliance/`（gitignored）；**不写被测模块任何文件**；无网络、无 DB、无外部命令 |

行级口径补正（2026-12-03 编码段，hifi §1.3 就地补注）：脚本**逐行扫描全部源码行**（import 声明行与注释行同样计入命中并如实列出，不按行类型过滤）；**同一行同一符号重复出现只记一行**（调用点按"符号级"计数），同一行不同符号各记一行。CSV 与 §3 明细因此逐行一一对应。

### 2.2 两套符号集（原文照录 hifi §1.3）

- **国密符号集（G 类）**：`Sm2Service`、`Sm3Service`、`Sm4Service`、`CipherEnvelope`、`KeyProvider`、`VersionedKeyProvider`、`LocalFileKeyProvider`、`KmsKeyProvider`、`Sm2KeyPair`。
- **非国密密码学符号集（P 类）**：`javax.crypto`、`SecretKeySpec`、`Cipher.getInstance`、`KeyGenerator.getInstance`、`MessageDigest.getInstance`、`org.bouncycastle`、`java.security.SecureRandom`、`KeyPairGenerator`。
- 匹配按**标识符边界**（避免 `Sm3Service` 被 `Sm3ServiceX` 误命中）；命中记录"文件路径 + 行号 + 符号名"。

### 2.3 判定规则（每模块必落一类，无"待定"）

| 类型 | 判定条件 | 报告措辞 |
| --- | --- | --- |
| **G0** | 模块为 `common/crypto` 本体 | 实现本体（非调用方，另行单独审查其内部合规） |
| **G1** | 命中 G 类 ≥1 处 | 国密调用（逐条列明） |
| **G2** | 无 G 类命中，且命中 P 类 ≥1 处 | 非国密密码学（进 §4 定论表） |
| **G3** | G 类与 P 类均零命中 | 无密码学运算（业务面不涉密 / 无主源码） |

> G1 与 P 类命中可并存：判定按 G1 记，P 类命中另行单列（避免"有国密就掩盖非国密"）。

### 2.4 复算入口

```powershell
pwsh -File scripts/compliance/crypto-usage-audit.ps1
```

- 脚本版本：`1.0.0`；本次 `RunId = 20261203-133439`；退出码 0（自校验全过）。
- 三条不变量（脚本自校验，违反即退出码 2）：① 四类判定之和 = 模块数；② 模块数 = 根 `pom.xml` `<module>` 数；③ 每条命中可在源码 `file:line` 复现该符号。

## §3 调用路径清单

### 3.1 模块判定表（24 行）

| 模块 | 判定 | 调用点数 | 一句话用途 |
| --- | --- | --- | --- |
| common/errorcode | G3 | 0 | 无密码学运算（错误码定义） |
| common/pagination | G3 | 0 | 无密码学运算（分页组件） |
| common/logging | G3 | 0 | 无密码学运算（日志横切） |
| common/auth | G2 | 3 | JWT 解码密钥封装（HS256，非国密；ADR-005 鉴权基线） |
| common/crypto | G0 | 85 | 国密实现本体（全平台唯一加解密入口） |
| common/idempotency | G3 | 0 | 无密码学运算（幂等组件） |
| common/evidence-client | G3 | 0 | 无密码学运算（存证埋点客户端） |
| common/model-gateway | G3 | 0 | 无密码学运算（模型网关抽象） |
| common/vector-store | G2 | 1 | 内部索引寻址 SHA-256（非业务保密面） |
| common/guardrail | G3 | 0 | 无密码学运算（护栏框架） |
| std-adapter | G1 | 3 | DID 互认标准 API 的 SM2 验签 |
| connector-sdk | G3 | 0 | 无密码学运算（连接器 SDK 骨架） |
| services/example-service | G1 | 7 | 示例业务 SM4 加解密 + 演示密钥源 |
| services/kms | G1 | 22 | 根密钥信封加密与 SM2 密钥对托管签名 |
| services/subject-service | G1 | 7 | 证照/法人信息 SM4 加密与 SM3 摘要 |
| services/did | G1 | 6 | DID 文档本地 SM2 验签 |
| services/space-service | G3 | 0 | 无密码学运算（空间域） |
| services/catalog-service | G3 | 0 | 无密码学运算（目录域） |
| services/contract-service | G1 | 16 | 成交文本 SM4 加密与条款/内容 SM3 摘要 |
| services/gateway-service | G3 | 0 | 无密码学运算（网关路由；鉴权逻辑在 common/auth） |
| services/delivery-service | G1 | 17 | 交付包/沙箱导出 SM4 加密与 SM3 校验 |
| services/connector-service | G1 | 3 | 连接器凭证 SM4 加密 |
| services/metering-billing | G3 | 0 | 无密码学运算（计量计费） |
| services/evidence-service | G1 | 23 | 存证三摘要与区块哈希 SM3 |

### 3.2 调用点明细表（193 行，与 CSV 同 RunId 同源）

> 说明：`import` 行表示类型引用声明、注释行不构成执行路径，均如实列出（不改变 §2.3 判定）；"用途"列按 hifi §2 由人工补齐。

| 模块 | 文件:行 | 符号 | 类别 | 用途 |
| --- | --- | --- | --- | --- |
| common/auth | common/auth/src/main/java/com/ctds/common/auth/GatewayAuthAutoConfiguration.java:7 | javax.crypto | P | 导入 javax.crypto（类型引用声明，非执行路径） |
| common/auth | common/auth/src/main/java/com/ctds/common/auth/GatewayAuthAutoConfiguration.java:7 | SecretKeySpec | P | 导入 SecretKeySpec（类型引用声明，非执行路径） |
| common/auth | common/auth/src/main/java/com/ctds/common/auth/GatewayAuthAutoConfiguration.java:56 | SecretKeySpec | P | 网关 JWT 解码密钥封装（HS256 HMAC，非国密；ADR-005 鉴权基线内选择） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CipherEnvelope.java:9 | CipherEnvelope | G | SM4 信封版式（magic/版本/IV/密钥版本/标签）常量与组装 |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CipherEnvelope.java:24 | CipherEnvelope | G | SM4 信封版式（magic/版本/IV/密钥版本/标签）常量与组装 |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:29 | KeyProvider | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:30 | KeyProvider | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:33 | KmsKeyProvider | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:37 | KeyProvider | G | 注释提及 KeyProvider（非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:39 | KeyProvider | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:40 | KeyProvider | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:44 | KeyProvider | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:45 | LocalFileKeyProvider | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:47 | LocalFileKeyProvider | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:52 | Sm4Service | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:52 | KeyProvider | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:53 | Sm4Service | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:58 | Sm2Service | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:59 | Sm2Service | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:64 | Sm3Service | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoAutoConfiguration.java:65 | Sm3Service | G | 国密组件装配（密钥源与 SM2/SM3/SM4 门面 Bean） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/CryptoProperties.java:54 | KmsKeyProvider | G | 注释提及 KmsKeyProvider（非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Inputs.java:48 | CipherEnvelope | G | 入参校验与错误码工厂（信封长度上界按版本口径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Inputs.java:87 | CipherEnvelope | G | 入参校验与错误码工厂（信封长度上界按版本口径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/KeyProvider.java:4 | KeyProvider | G | 注释提及 KeyProvider（非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/KeyProvider.java:7 | KeyProvider | G | SM4 密钥供给接口声明（唯一取密钥入口） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/KmsKeyProvider.java:21 | KmsKeyProvider | G | KMS 托管密钥供给（版本化 keyRef→密钥材料） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/KmsKeyProvider.java:21 | VersionedKeyProvider | G | KMS 托管密钥供给（版本化 keyRef→密钥材料） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/KmsKeyProvider.java:23 | KmsKeyProvider | G | KMS 托管密钥供给（版本化 keyRef→密钥材料） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/KmsKeyProvider.java:31 | KmsKeyProvider | G | KMS 托管密钥供给（版本化 keyRef→密钥材料） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/LocalFileKeyProvider.java:19 | LocalFileKeyProvider | G | 本地密钥文件供给（只读缓存、启动校验、v1 信封路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/LocalFileKeyProvider.java:19 | KeyProvider | G | 本地密钥文件供给（只读缓存、启动校验、v1 信封路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/LocalFileKeyProvider.java:21 | LocalFileKeyProvider | G | 本地密钥文件供给（只读缓存、启动校验、v1 信封路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/LocalFileKeyProvider.java:26 | LocalFileKeyProvider | G | 本地密钥文件供给（只读缓存、启动校验、v1 信封路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/LocalFileKeyProvider.java:31 | LocalFileKeyProvider | G | 本地密钥文件供给（只读缓存、启动校验、v1 信封路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/LocalFileKeyProvider.java:32 | LocalFileKeyProvider | G | 本地密钥文件供给（只读缓存、启动校验、v1 信封路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/LocalFileKeyProvider.java:36 | LocalFileKeyProvider | G | 本地密钥文件供给（只读缓存、启动校验、v1 信封路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/LocalFileKeyProvider.java:66 | LocalFileKeyProvider | G | 本地密钥文件供给（只读缓存、启动校验、v1 信封路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2KeyPair.java:8 | Sm2KeyPair | G | SM2 密钥对载体（toString 脱敏，不泄露密钥材料） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2KeyPair.java:12 | Sm2KeyPair | G | SM2 密钥对载体（toString 脱敏，不泄露密钥材料） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:4 | java.security.SecureRandom | P | 导入 java.security.SecureRandom（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:5 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:6 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:7 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:8 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:9 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:10 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:11 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:12 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:13 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:14 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:15 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:16 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:17 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:18 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:19 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:20 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:25 | KeyProvider | G | 注释提及 KeyProvider（非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:28 | Sm2Service | G | SM2 签名/验签/加解密门面（BC 轻量 API，C1C3C2 + DER） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:40 | Sm2KeyPair | G | SM2 签名/验签/加解密门面（BC 轻量 API，C1C3C2 + DER） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm2Service.java:46 | Sm2KeyPair | G | SM2 签名/验签/加解密门面（BC 轻量 API，C1C3C2 + DER） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm3Service.java:4 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm3Service.java:5 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm3Service.java:13 | Sm3Service | G | SM3 摘要门面（64 位小写 hex，空消息有定义） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:4 | java.security.SecureRandom | P | 导入 java.security.SecureRandom（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:7 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:8 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:9 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:10 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:11 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:12 | org.bouncycastle | P | 导入 org.bouncycastle（类型引用声明，非执行路径） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:20 | Sm4Service | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:22 | CipherEnvelope | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:24 | KeyProvider | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:27 | Sm4Service | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:27 | KeyProvider | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:35 | CipherEnvelope | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:40 | VersionedKeyProvider | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:54 | CipherEnvelope | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:55 | CipherEnvelope | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:66 | CipherEnvelope | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:70 | CipherEnvelope | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:71 | VersionedKeyProvider | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:75 | CipherEnvelope | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:79 | CipherEnvelope | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/Sm4Service.java:82 | CipherEnvelope | G | SM4/GCM 门面（12B 随机 IV、CTSE v1/v2 信封、篡改必拒） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/VersionedKeyProvider.java:8 | VersionedKeyProvider | G | 版本化密钥供给接口声明（轮换后旧密文按版本解密） |
| common/crypto | common/crypto/src/main/java/com/ctds/common/crypto/VersionedKeyProvider.java:8 | KeyProvider | G | 版本化密钥供给接口声明（轮换后旧密文按版本解密） |
| common/vector-store | common/vector-store/src/main/java/com/ctds/common/vectorstore/EmbeddingTexts.java:51 | MessageDigest.getInstance | P | 向量文本内部索引寻址摘要（SHA-256；非业务保密面，报告 §4 ②） |
| std-adapter | std-adapter/src/main/java/com/ctds/std/did/MockDidInteropStandardApi.java:3 | Sm2Service | G | 导入 Sm2Service（类型引用声明，非执行路径） |
| std-adapter | std-adapter/src/main/java/com/ctds/std/did/MockDidInteropStandardApi.java:22 | Sm2Service | G | 跨空间 DID 互认标准 API 的 SM2 验签（Mock 适配器） |
| std-adapter | std-adapter/src/main/java/com/ctds/std/did/MockDidInteropStandardApi.java:32 | Sm2Service | G | 跨空间 DID 互认标准 API 的 SM2 验签（Mock 适配器） |
| services/example-service | services/example-service/src/main/java/com/ctds/example/application/SecretNoteService.java:3 | Sm4Service | G | 导入 Sm4Service（类型引用声明，非执行路径） |
| services/example-service | services/example-service/src/main/java/com/ctds/example/application/SecretNoteService.java:23 | Sm4Service | G | 示例业务：密文笔记的 SM4 文本加解密 |
| services/example-service | services/example-service/src/main/java/com/ctds/example/application/SecretNoteService.java:25 | Sm4Service | G | 示例业务：密文笔记的 SM4 文本加解密 |
| services/example-service | services/example-service/src/main/java/com/ctds/example/infrastructure/DemoKeyProviderConfig.java:4 | KeyProvider | G | 导入 KeyProvider（类型引用声明，非执行路径） |
| services/example-service | services/example-service/src/main/java/com/ctds/example/infrastructure/DemoKeyProviderConfig.java:7 | java.security.SecureRandom | P | 导入 java.security.SecureRandom（类型引用声明，非执行路径） |
| services/example-service | services/example-service/src/main/java/com/ctds/example/infrastructure/DemoKeyProviderConfig.java:12 | KeyProvider | G | 注释提及 KeyProvider（非执行路径） |
| services/example-service | services/example-service/src/main/java/com/ctds/example/infrastructure/DemoKeyProviderConfig.java:22 | KeyProvider | G | 示例密钥源 Bean（演示用内存密钥，非生产路径） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyManagementService.java:4 | Sm4Service | G | 导入 Sm4Service（类型引用声明，非执行路径） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyManagementService.java:13 | java.security.SecureRandom | P | 导入 java.security.SecureRandom（类型引用声明，非执行路径） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyManagementService.java:22 | KmsKeyProvider | G | 注释提及 KmsKeyProvider（非执行路径） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyManagementService.java:38 | Sm4Service | G | KMS 密钥管理：根密钥信封加密数据密钥（SM4） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyManagementService.java:41 | Sm4Service | G | KMS 密钥管理：根密钥信封加密数据密钥（SM4） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyManagementService.java:89 | KmsKeyProvider | G | 注释提及 KmsKeyProvider（非执行路径） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyPairService.java:4 | Sm2KeyPair | G | 导入 Sm2KeyPair（类型引用声明，非执行路径） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyPairService.java:5 | Sm2Service | G | 导入 Sm2Service（类型引用声明，非执行路径） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyPairService.java:6 | Sm4Service | G | 导入 Sm4Service（类型引用声明，非执行路径） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyPairService.java:34 | Sm2Service | G | KMS SM2 密钥对生成与托管（主体/DID 签发用） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyPairService.java:35 | Sm4Service | G | KMS SM2 密钥对生成与托管（主体/DID 签发用） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyPairService.java:37 | Sm2Service | G | KMS SM2 密钥对生成与托管（主体/DID 签发用） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyPairService.java:38 | Sm4Service | G | KMS SM2 密钥对生成与托管（主体/DID 签发用） |
| services/kms | services/kms/src/main/java/com/ctds/kms/application/KeyPairService.java:50 | Sm2KeyPair | G | KMS SM2 密钥对生成与托管（主体/DID 签发用） |
| services/kms | services/kms/src/main/java/com/ctds/kms/infrastructure/RootKeyConfig.java:4 | KeyProvider | G | 导入 KeyProvider（类型引用声明，非执行路径） |
| services/kms | services/kms/src/main/java/com/ctds/kms/infrastructure/RootKeyConfig.java:5 | Sm4Service | G | 导入 Sm4Service（类型引用声明，非执行路径） |
| services/kms | services/kms/src/main/java/com/ctds/kms/infrastructure/RootKeyConfig.java:16 | KeyProvider | G | 注释提及 KeyProvider（非执行路径） |
| services/kms | services/kms/src/main/java/com/ctds/kms/infrastructure/RootKeyConfig.java:24 | KeyProvider | G | KMS 根密钥装配（环境变量注入、空值 fail-fast） |
| services/kms | services/kms/src/main/java/com/ctds/kms/infrastructure/RootKeyConfig.java:35 | Sm4Service | G | KMS 根密钥装配（环境变量注入、空值 fail-fast） |
| services/kms | services/kms/src/main/java/com/ctds/kms/infrastructure/RootKeyConfig.java:35 | KeyProvider | G | KMS 根密钥装配（环境变量注入、空值 fail-fast） |
| services/kms | services/kms/src/main/java/com/ctds/kms/infrastructure/RootKeyConfig.java:36 | Sm4Service | G | KMS 根密钥装配（环境变量注入、空值 fail-fast） |
| services/kms | services/kms/src/main/java/com/ctds/kms/interfaces/KeySupplyController.java:14 | KmsKeyProvider | G | 注释提及 KmsKeyProvider（非执行路径） |
| services/subject-service | services/subject-service/src/main/java/com/ctds/subject/application/CertificationService.java:3 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/subject-service | services/subject-service/src/main/java/com/ctds/subject/application/CertificationService.java:4 | Sm4Service | G | 导入 Sm4Service（类型引用声明，非执行路径） |
| services/subject-service | services/subject-service/src/main/java/com/ctds/subject/application/CertificationService.java:75 | Sm4Service | G | 主体证照/法人信息 SM4 加密与 SM3 摘要 |
| services/subject-service | services/subject-service/src/main/java/com/ctds/subject/application/CertificationService.java:76 | Sm3Service | G | 主体证照/法人信息 SM4 加密与 SM3 摘要 |
| services/subject-service | services/subject-service/src/main/java/com/ctds/subject/application/CertificationService.java:85 | Sm4Service | G | 主体证照/法人信息 SM4 加密与 SM3 摘要 |
| services/subject-service | services/subject-service/src/main/java/com/ctds/subject/application/CertificationService.java:86 | Sm3Service | G | 主体证照/法人信息 SM4 加密与 SM3 摘要 |
| services/subject-service | services/subject-service/src/main/java/com/ctds/subject/infrastructure/DidIssuanceClient.java:24 | KmsKeyProvider | G | 注释提及 KmsKeyProvider（非执行路径） |
| services/did | services/did/src/main/java/com/ctds/did/infrastructure/DidKmsHttpClient.java:21 | KmsKeyProvider | G | 注释提及 KmsKeyProvider（非执行路径） |
| services/did | services/did/src/main/java/com/ctds/did/infrastructure/Sm2SignatureVerifier.java:3 | Sm2Service | G | 导入 Sm2Service（类型引用声明，非执行路径） |
| services/did | services/did/src/main/java/com/ctds/did/infrastructure/Sm2SignatureVerifier.java:9 | Sm2Service | G | 注释提及 Sm2Service（非执行路径） |
| services/did | services/did/src/main/java/com/ctds/did/infrastructure/Sm2SignatureVerifier.java:14 | Sm2Service | G | DID 文档签名本地 SM2 验签 |
| services/did | services/did/src/main/java/com/ctds/did/infrastructure/Sm2SignatureVerifier.java:16 | Sm2Service | G | DID 文档签名本地 SM2 验签 |
| services/did | services/did/src/main/java/com/ctds/did/infrastructure/SubjectStatusHttpClient.java:20 | KmsKeyProvider | G | 注释提及 KmsKeyProvider（非执行路径） |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/application/ContractCommandService.java:4 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/application/ContractCommandService.java:50 | Sm4Service | G | 注释提及 Sm4Service（非执行路径） |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/application/ContractCommandService.java:74 | Sm3Service | G | 成交文本 SM4 密文落库 + 规范化 JSON 的 SM3 内容哈希 |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/application/ContractCommandService.java:83 | Sm3Service | G | 成交文本 SM4 密文落库 + 规范化 JSON 的 SM3 内容哈希 |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/domain/ClauseFramework.java:3 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/domain/ClauseFramework.java:31 | Sm3Service | G | 合约条款框架 SM3 指纹（静态门面复用） |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/domain/ClauseFramework.java:139 | Sm3Service | G | 注释提及 Sm3Service（非执行路径） |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/domain/ContractCanonicalizer.java:3 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/domain/ContractCanonicalizer.java:40 | Sm3Service | G | 合约规范化 JSON 内容哈希（SM3） |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/domain/DealTextCipher.java:5 | Sm4Service | G | 注释提及 Sm4Service（非执行路径） |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/infrastructure/Sm4DealTextCipher.java:3 | Sm4Service | G | 导入 Sm4Service（类型引用声明，非执行路径） |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/infrastructure/Sm4DealTextCipher.java:18 | Sm4Service | G | 成交文本/签名值密文列加解密实现（SM4） |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/infrastructure/Sm4DealTextCipher.java:21 | Sm4Service | G | 成交文本/签名值密文列加解密实现（SM4） |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/interfaces/ContractCommandController.java:6 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/interfaces/ContractCommandController.java:36 | Sm3Service | G | 合约命令接口装配 SM3 门面 |
| services/contract-service | services/contract-service/src/main/java/com/ctds/contract/interfaces/ContractCommandController.java:39 | Sm3Service | G | 合约命令接口装配 SM3 门面 |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/application/DeliveryCommandService.java:3 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/application/DeliveryCommandService.java:4 | Sm4Service | G | 导入 Sm4Service（类型引用声明，非执行路径） |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/application/DeliveryCommandService.java:63 | Sm4Service | G | 交付包 SM4 加密与 SM3 完整性校验头 |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/application/DeliveryCommandService.java:64 | Sm3Service | G | 交付包 SM4 加密与 SM3 完整性校验头 |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/application/DeliveryCommandService.java:73 | Sm4Service | G | 交付包 SM4 加密与 SM3 完整性校验头 |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/application/DeliveryCommandService.java:74 | Sm3Service | G | 交付包 SM4 加密与 SM3 完整性校验头 |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/application/SandboxExportService.java:3 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/application/SandboxExportService.java:4 | Sm4Service | G | 导入 Sm4Service（类型引用声明，非执行路径） |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/application/SandboxExportService.java:59 | Sm4Service | G | 沙箱结果导出 SM4 加密与 SM3 摘要 |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/application/SandboxExportService.java:60 | Sm3Service | G | 沙箱结果导出 SM4 加密与 SM3 摘要 |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/application/SandboxExportService.java:71 | Sm4Service | G | 沙箱结果导出 SM4 加密与 SM3 摘要 |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/application/SandboxExportService.java:71 | Sm3Service | G | 沙箱结果导出 SM4 加密与 SM3 摘要 |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/config/DeliveryProperties.java:12 | KeyProvider | G | 注释提及 KeyProvider（非执行路径） |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/config/DeliveryProperties.java:152 | KeyProvider | G | 注释提及 KeyProvider（非执行路径） |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/infrastructure/SandboxWorkspaceStore.java:3 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/infrastructure/SandboxWorkspaceStore.java:50 | Sm3Service | G | 沙箱工作区文件完整性摘要（SM3） |
| services/delivery-service | services/delivery-service/src/main/java/com/ctds/delivery/infrastructure/SandboxWorkspaceStore.java:52 | Sm3Service | G | 沙箱工作区文件完整性摘要（SM3） |
| services/connector-service | services/connector-service/src/main/java/com/ctds/connector/infrastructure/CredentialCipher.java:3 | Sm4Service | G | 导入 Sm4Service（类型引用声明，非执行路径） |
| services/connector-service | services/connector-service/src/main/java/com/ctds/connector/infrastructure/CredentialCipher.java:26 | Sm4Service | G | 连接器凭证文本 SM4 加密 |
| services/connector-service | services/connector-service/src/main/java/com/ctds/connector/infrastructure/CredentialCipher.java:29 | Sm4Service | G | 连接器凭证文本 SM4 加密 |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceAuditOverviewService.java:3 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceAuditOverviewService.java:28 | Sm3Service | G | 审计总览摘要计算（SM3） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceAuditOverviewService.java:32 | Sm3Service | G | 审计总览摘要计算（SM3） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceReportService.java:4 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceReportService.java:56 | Sm3Service | G | 存证报告摘要（SM3） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceReportService.java:63 | Sm3Service | G | 存证报告摘要（SM3） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceTrailService.java:4 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceTrailService.java:40 | Sm3Service | G | 注释提及 Sm3Service（非执行路径） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceTrailService.java:63 | Sm3Service | G | 存证链路主体/内容摘要（SM3） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceTrailService.java:69 | Sm3Service | G | 存证链路主体/内容摘要（SM3） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceVerifyService.java:3 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceVerifyService.java:38 | Sm3Service | G | 存证核验重算摘要（SM3） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceVerifyService.java:42 | Sm3Service | G | 存证核验重算摘要（SM3） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceWriteService.java:3 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceWriteService.java:53 | Sm3Service | G | 存证写入三摘要（SM3） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/application/EvidenceWriteService.java:59 | Sm3Service | G | 存证写入三摘要（SM3） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/domain/EvidenceDigests.java:3 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/domain/EvidenceDigests.java:40 | Sm3Service | G | 存证摘要算法（主体 DID/内容/区块哈希，SM3） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/domain/EvidenceDigests.java:53 | Sm3Service | G | 存证摘要算法（主体 DID/内容/区块哈希，SM3） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/domain/EvidenceDigests.java:75 | Sm3Service | G | 存证摘要算法（主体 DID/内容/区块哈希，SM3） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/infrastructure/LocalLedgerEvidenceGateway.java:3 | Sm3Service | G | 导入 Sm3Service（类型引用声明，非执行路径） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/infrastructure/LocalLedgerEvidenceGateway.java:35 | Sm3Service | G | 本地账本存证网关（SM3 区块哈希） |
| services/evidence-service | services/evidence-service/src/main/java/com/ctds/evidence/infrastructure/LocalLedgerEvidenceGateway.java:39 | Sm3Service | G | 本地账本存证网关（SM3 区块哈希） |

### 3.3 一致性声明

- 明细表 **193 行** = 同 `RunId` 明细 CSV 数据行 **193 行**（`build-output/compliance/crypto-usage-20261203-133439.csv`）；G 类 161 处 + P 类 32 处。
- 模块判定表 **24 行** = 根 `pom.xml` `<module>` 数 **24**；四类判定之和 **24**。
- 报告数字与上述产物同源；若复跑数字变化，**以脚本重算为准**，本报告须随重跑结果更新。

## §4 非国密使用定论

| # | 事实 | 分类 | 依据 | 处置（承接对象） |
| --- | --- | --- | --- | --- |
| ① | 网关 JWT 校验用 **HS256**（`common/auth/src/main/java/com/ctds/common/auth/GatewayAuthAutoConfiguration.java:56`） | **合规豁免** | `docs/adr/ADR-005-*.md:34` 鉴权基线明文："JWT（**SM2 签名可选增强**）+ RBAC" → HS256 属基线内选择，非未授权旁路 | 本卡不整改；"SM2 签名增强"作为可选演进登记 |
| ② | 向量文本摘要用 **SHA-256**（`common/vector-store/src/main/java/com/ctds/common/vectorstore/EmbeddingTexts.java:51`） | **合规豁免（限用途）** | 用途 = 内部索引寻址，非业务保密/对外摘要，不承载数据保密性 | 本卡不整改；若未来对外暴露该摘要须重评 |
| ③ | **TLS 传输加密缺口 G-01** 未落地 | **已登记缺口 → 需整改** | `docs/domain/等保三级控制项映射清单.md` §6（G-01，`:158`）；`docs/designs/WBS-2.6.3-hifi.md:108` | 登记 `GAP-01`，承接 = 部署/运维批次（不属本卡） |
| ④ | KMS ↔ 业务**内网明文 HTTP** | **已登记缺口 → 需评估** | `docs/designs/WBS-2.6.3-hifi.md:108`；`KmsKeyProvider` 走 `ctds.crypto.kms.base-url` | 登记 `GAP-03`，承接 = KMS 通道加固卡 |
| ⑤ | 交付"接收方密钥分发"未实现；>64MiB 加密不支持（硬上限） | **能力缺口（非合规违规）** | `docs/domain/数据分类分级规范.md:174`；`common/crypto/src/main/java/com/ctds/common/crypto/Inputs.java:12`；`docs/designs/WBS-3.5.3-hifi.md:309` | 登记 `GAP-06` / `GAP-07`，承接 = 后续交付域卡 |

> 判定纪律：每条均引实证条款；无依据可引者一律落"需整改"，未以"看起来不严重"豁免。

### 4.1 唯一入口不可绕过结论（ADR-006 §3 / §5.4）

**依据条款**：ADR-006 §3「唯一入口」= 平台内 SM2/SM3/SM4 运算一律经 `com.ctds.common.crypto`；§5.4「不可绕过边界」= 全平台任何 SM2/SM3/SM4 运算不得绕过本组件自行实现，明确由 4.3.3 按国密调用路径全覆盖审查校验。

**判定过程（以 §3 明细 193 行为证据面）**：

| 检查 | 结果 |
| --- | --- |
| G1 的 9 个模块（161 处 G 类命中）是否全部经门面 | ✅ 命中符号全为 `Sm2Service` / `Sm3Service` / `Sm4Service` 与信封/密钥提供者接口（`CipherEnvelope`、`KeyProvider`、`VersionedKeyProvider`、`LocalFileKeyProvider`、`KmsKeyProvider`、`Sm2KeyPair`）；**无任何模块直接调用 BC 低层 `SM2Signer` / `SM3Digest` / `SM4Engine` 做业务运算** |
| 是否存在自建 JCE 路径 | ✅ `Cipher.getInstance` **0 命中**、`KeyGenerator.getInstance` **0 命中**、`java.security.KeyPairGenerator` **0 命中**、`MessageDigest.getInstance("SM3")` **0 命中**；`MessageDigest.getInstance` **主源码仅 1 处**（`common/vector-store` 的 SHA-256 索引寻址，非国密面，见 §4②；另 1 处在测试辅助方法，非主源码面） |
| G0 实现本体内部口径（hifi §1.4「另行单独审查」的落点） | ✅ `common/crypto` 内 26 处 P 类命中 = BC import 24 + `SecureRandom` 2：BC 以**轻量 API 直用**方式实现三算法、**不注册全局 JCE Provider**；`SecureRandom` 仅作 IV 与密钥材料随机源，不含算法实现 → 符合 §3（运算收敛于本组件）与 §5.4（实现只此一处） |
| 是否存在旁路式自实现 | ✅ 无（193 条明细中不存在"业务模块内出现密码算法常量/自写 SM 运算"的迹象；本卡零 `src/main` 改动，审查基线 = 当前仓库主源码） |

**结论**：**未发现绕过路径——ADR-006 §3 唯一入口成立、§5.4 不可绕过边界成立**（证据 = 本报告 §3 全量明细 + `build-output/compliance/crypto-usage-20261203-133439.csv`，可复算）。

**方法边界（诚实声明）**：本审查为**静态符号级全量扫描**，不能排除运行时以反射/字符串拼接方式加载算法的情形（当前主源码无此类模式）；如需更强的动态保证，归 WBS-4.3.2 渗透与对抗测试，不在本卡范围。

## §5 算法合规测试

### 5.1 SM2（签名）

| 项 | 内容 |
| --- | --- |
| 向量/锚点来源 | `common/crypto/src/test/java/com/ctds/common/crypto/ComplianceVectorTest.java` SM2 段（2026-12-03 编码段）：固定私钥 d + 固定随机数流 + 固定消息 M + 默认用户 ID，锁定公钥点、r、s 与 M 的 SM3 摘要。全部数值**由测试运行实际算出后回填**，无任何凭记忆誊写 |
| 来源声明（诚实口径） | **自造固定值的回归基准线，非 GB/T 32918 附录示例，不得表述为标准向量**；锚点由测试侧 BC `SM2Signer` 独立构造、**不经 `Sm2Service` 门面**（门面未开放固定 k 入口，为其开口即改主源码）→ 锚点覆盖 BC 算法行为，**不代表门面确定性**；门面与锚点算法口径一致由 A3 验证 |
| 对应标准条目 | GB/T 32918.2（签名算法，DER 编码）；曲线 `sm2p256v1`；用户标识取国标默认值 |
| 覆盖项（A1~A4） | A1 同一 (d,k,M) 两次签名逐字节一致；A2 公钥点 / r / s / SM3 摘要与锁定值逐字节一致；A3 门面 `verify(M, 锚点签名, 锚点公钥)` = true；A4 篡改 r 或 s 末字节（DER 结构保持合法）→ false |
| 未覆盖项 | GB/T 32918 附录固定 k 示例（标准原文不可得，同类证据缺口见 GAP-02）；SM2 加密（C1C3C2）确定性锚点（观察项 GAP-08）；跨实现互操作（GAP-04） |
| 结论 | **有条件达标**（条件 = 锚点为自造回归基准线；跨实现互操作待补） |

### 5.2 SM3（摘要）

| 项 | 内容 |
| --- | --- |
| 向量/锚点来源 | `ComplianceVectorTest.sm3MatchesGbt32905Examples`：GB/T 32905-2016 附录 A 示例 1（`"abc"`）与示例 2（64 字节 `"abcd"×16`）；数值来源 = OpenSSL 3.5.5 / BC 1.85.2 / Python gmssl **三重独立实现交叉一致后锁定**（非原文逐字核对） |
| 对应标准条目 | GB/T 32905-2016 附录 A 示例 1 / 示例 2 |
| 覆盖项 | 两示例摘要值；空消息摘要"有定义且稳定"（不宣称标准出处）；门面与 BC 直算一致；输出 64 位小写 hex |
| 未覆盖项 | 标准原文逐字核对（GAP-02）；多分组长度边界（55/56/64 字节）专项用例 |
| 结论 | **有条件达标**（条件 = 示例数值为三重实现交叉一致，未与原文逐字核对） |

### 5.3 SM4（分组加密 / GCM 信封）

| 项 | 内容 |
| --- | --- |
| 向量/锚点来源 | `ComplianceVectorTest.sm4SingleBlockMatchesGbt32907Example1`（GB/T 32907-2016 附录 A 例 1）与 `sm4OneMillionIterationChainMatchesComputedValue`（例 2，10⁶ 迭代链）；数值来源同 SM3（三重实现一致，非原文）；`Sm4ServiceV1RegressionTest`（本次补齐，B1~B4） |
| 对应标准条目 | GB/T 32907-2016 附录 A 例 1 / 例 2；组件实现 = SM4/GCM/NoPadding（AEAD），12B 随机 IV，`CTSE` v1/v2 信封（v2 追加 4B 密钥版本） |
| 覆盖项 | 单块标准示例；10⁶ 迭代链；组件自洽往返；**v1 版式**（第 5 字节 = `0x01`、总长 = 4+1+12+明文+16）；v1 解密回原文；两次加密 IV/body 互异；v1↔v2 差异仅 4B 密钥版本段（构造侧同一 IV/body 逐字节对照：去掉版本段后 IV + 密文 + 标签完全一致） |
| 未覆盖项 | 标准原文逐字核对（GAP-02）；CBC/CTR 等其他模式（组件只用 GCM，无需覆盖）；按算法/分支的覆盖率切片（GAP-05） |
| 结论 | **有条件达标**（条件 = 示例数值为三重实现交叉一致；原文核对待补） |

**本次测试执行证据**（2026-12-03 编码段）：

- `mvn -B -ntp -pl common/crypto test checkstyle:check` → **67 例全绿、0 失败 0 跳过、checkstyle 0 违规、BUILD SUCCESS**（含新增 SM2 锚点 7 例、SM4 v1 回归 4 例）。**Surefire 摘录（2026-12-04 评审修复批复跑，B4 断言强化后）**：`Tests run: 67, Failures: 0, Errors: 0, Skipped: 0`；其中 `ComplianceVectorTest` = `Tests run: 12`、`Sm4ServiceV1RegressionTest` = `Tests run: 4`；checkstyle `0 violations`。
- 测试先行留痕（红相 6 例，逐例留痕）：A2 四条锚点断言首跑失败——`sm2AnchorPublicKeyMatchesLockedValue` / `sm2AnchorSignatureRMatchesLockedValue` / `sm2AnchorSignatureSMatchesLockedValue` / `sm2AnchorMessageDigestMatchesLockedValue`（占位常量 vs 实际计算值）；A3 `sm2AnchorSignatureVerifiesThroughFacade` 与 A4 `tamperedSm2AnchorSignatureIsRejected` 首跑异常（占位公钥非合法 hex → `CRYPTO_INPUT_INVALID`），回填实际值后转绿。**诚实说明**：A4 的"篡改后验签为 false"判别力**未由红相演示**（其红因是入参校验失败，非断言逻辑被触发），该判别力由绿相断言正向保证（篡改 r / 篡改 s 各一条）。
- 红相原始输出（`build-output/w433-red.log` 等）为 gitignored 时点产物，已不在工作区；上述用例名与计数为可核留痕（与任务卡 §七 编码段、日志 `-1552` 记载一致）。
- SM4 v1 回归 4 例首跑即绿（实现已在，无主源码改动，性质 = 回归固化，未伪造红相）。

## §6 缺口清单

> **编号体系说明**：`GAP-nn` 为**本报告**缺口编号（GAP-01~08），与 `docs/domain/等保三级控制项映射清单.md` 的 `G-nn`（G-01 传输加密等）**是两套编号**，请勿混用；对应关系在各行括注。

| 编号 | 事实 | 性质 | 承接对象 | 是否阻塞测评 |
| --- | --- | --- | --- | --- |
| GAP-01 | 传输加密（国密 TLS/TLCP）无实现且无显式工作包（等保 **G-01** 的 TLS 部分） | 已登记缺口 → 需整改 | 部署/运维批次 | **是** |
| GAP-02 | SM3/SM4 标准示例数值为三重实现交叉一致，未与标准原文逐字核对（既有等保清单 `:48`「组件已实现并过国标向量测试」措辞偏强，以本报告口径为准，待测评资料批次回溯改写） | 证据缺口 | 测评资料准备批次（原文可得时） | 否 |
| GAP-03 | KMS ↔ 业务内网明文 HTTP（等保 **G-01** 的组件↔KMS 明文合并项，非等保 G-03） | 已登记缺口 → 需评估 | KMS 通道加固卡 | **是** |
| GAP-04 | SM2 跨实现互操作未做（本机无 OpenSSL / Python gmssl） | 能力缺口 | 环境具备后另卡补做 | 否 |
| GAP-05 | 无按算法/分支的覆盖率统计（现有 jacoco 为模块级） | 证据缺口 | 后续质量批次（可选） | 否 |
| GAP-06 | 交付"接收方密钥分发"未实现 | 能力缺口（非合规违规） | 后续交付域卡 | 否 |
| GAP-07 | >64MiB 文件加密不支持（硬上限，流式分块未做） | 能力缺口 | 后续交付域卡 / ADR-006 演进 | 否 |
| GAP-08 | SM2 加密（C1C3C2）确定性锚点未做（本卡仅签名锚点） | 观察项 | 后续算法证据批次 | 否 |

## §7 附录

### 7.1 复算命令与预期数字

```powershell
# 调用路径清单（预期：模块 24；G0=1 G1=9 G2=2 G3=12；G 161 / P 32；退出码 0）
pwsh -File scripts/compliance/crypto-usage-audit.ps1

# 算法证据与回归（预期：67 例全绿、checkstyle 0）
mvn -B -ntp -pl common/crypto test checkstyle:check

# 仅本卡新增证据（Surefire 3.x 多类用逗号分隔；hifi §8 的 "+" 写法实测不生效，已就地补正）
mvn -B -ntp -pl common/crypto test "-Dtest=ComplianceVectorTest,Sm4ServiceV1RegressionTest"
```

### 7.2 产物路径（gitignored，随本报告同 RunId）

- `build-output/compliance/crypto-usage-20261203-133439.csv`（明细 193 行，`purpose` 列留空待人工补，用途以本报告 §3.2 为准）
- `build-output/compliance/crypto-usage-20261203-133439-summary.json`（汇总计数）
- `build-output/compliance/crypto-usage-20261203-133439-audit.md`（人读版）
- 审查脚本：`scripts/compliance/crypto-usage-audit.ps1`（版本 1.0.0）

### 7.3 相关文件

- 编码契约：`docs/designs/WBS-4.3.3-hifi.md`（V1.0；§1.3/§8 含本次编码段就地补注）
- 业务走查单：`docs/manuals/WBS-4.3.3-国密合规验证-走查单.md`
- 证据测试：`common/crypto/src/test/java/com/ctds/common/crypto/ComplianceVectorTest.java`、`Sm4ServiceV1RegressionTest.java`
