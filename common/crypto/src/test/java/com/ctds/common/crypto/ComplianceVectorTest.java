package com.ctds.common.crypto;

import static org.assertj.core.api.Assertions.assertThat;

import java.io.IOException;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import org.bouncycastle.asn1.gm.GMNamedCurves;
import org.bouncycastle.asn1.x9.X9ECParameters;
import org.bouncycastle.crypto.CryptoException;
import org.bouncycastle.crypto.digests.SM3Digest;
import org.bouncycastle.crypto.engines.SM4Engine;
import org.bouncycastle.crypto.params.ECDomainParameters;
import org.bouncycastle.crypto.params.ECPrivateKeyParameters;
import org.bouncycastle.crypto.params.KeyParameter;
import org.bouncycastle.crypto.params.ParametersWithID;
import org.bouncycastle.crypto.params.ParametersWithRandom;
import org.bouncycastle.crypto.signers.SM2Signer;
import org.bouncycastle.crypto.signers.StandardDSAEncoding;
import org.bouncycastle.util.BigIntegers;
import org.bouncycastle.util.encoders.Hex;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.Timeout;

/**
 * B8 合规性算法正确性测试（hifi 引文核对义务的执行与留痕）：
 *
 * 【数值来源声明——2026-09-08 本编码会话】
 * 本机网络无法访问标准原文（GB/T 文档站与代码托管站均不可达），为防"凭记忆臆造密码学数值"，
 * 采用三重独立实现交叉计算并全部一致后锁定：
 *   ① OpenSSL 3.5.5（C 实现，WSL 命令行）
 *   ② BouncyCastle 1.85.2（Java 实现，SMCheck 独立计算）
 *   ③ Python gmssl（纯 Python 实现，venv 独立计算）
 * 单块示例与 ①②③ 及公开广泛记载的 GB/T 32907 例1 / GB/T 32905 例1、例2 一致；
 * 1e6 迭代链值以三实现一致计算值为准（AI 记忆值与计算值不符时，信计算不信记忆——教训登记日志）。
 * 【遗留义务 → 已登记 GAP-02】标准原文逐字核对在 4.3.3（国密合规验证）**未补齐**，已登记为 GAP-02
 * （承接 = 测评资料准备批次；见 docs/reports/WBS-4.3.3-国密合规验证报告-2026-12-03.md §6）；
 * SM2 固定 k 标准示例向量同因原文不可达未凭记忆写入，SM2 正确性以双向用例 + C1C3C2/DER 结构断言 + 外部测评兜底。
 */
class ComplianceVectorTest {

    private static final byte[] GB_KEY = hex("0123456789abcdeffedcba9876543210");

    // ===== SM2 回归基准线（WBS-4.3.3 hifi §4.1，Q2-A；A1~A4）=====
    // 【来源声明（三重红线，hifi §4.1）】
    // 1. 锚点由本测试侧用 BouncyCastle SM2Signer 独立构造（固定私钥 + 固定随机数流 + 固定消息），
    //    不经 Sm2Service 门面（门面未开放固定 k 入口，为其开口即改主源码，超本卡范围）——
    //    本锚点覆盖 BC 算法行为，**不代表门面确定性**；门面与锚点算法口径一致由 A3 验证。
    // 2. 本锚点是本项目自造固定值的回归基准线，**不是 GB/T 32918 附录示例，不得表述为标准向量**。
    // 3. 下列十六进制值全部由本测试运行实际算出后回填（占位值先跑红、取实际值再锁定），
    //    无任何凭记忆誊写（含私钥、公钥、r/s、摘要）。
    private static final String SM2_ANCHOR_D_HEX =
            "3f2a1c8e5b7d90462ae3f1c0b9d87a6c5e4f3021d8b7a695c4e3f2017d6b5a49";
    private static final String SM2_USER_ID_TEXT = "1234567812345678";
    private static final byte[] SM2_ANCHOR_MESSAGE =
            "CTDS-WBS-4.3.3-SM2-ANCHOR-V1".getBytes(StandardCharsets.US_ASCII);
    private static final String SM2_ANCHOR_PUBLIC_KEY_HEX =
            "0497807e0776a138506164402360aacc42b77ac263df9665672d56595be2bdf87"
                    + "0c62bda2b85056134d72dec7b63888eae6bd1c0d8c81d1ab4351b9926df1bed41";
    private static final String SM2_ANCHOR_R_HEX =
            "0c1b032a6b70cceedc10d6135c3cf3ea9cd10825538160e65c84106870a6cb1e";
    private static final String SM2_ANCHOR_S_HEX =
            "45cafea842ee0571ec93f72bef5cde39198d45d1900759ddc34ea476093fd066";
    private static final String SM2_ANCHOR_SM3_HEX =
            "ce75a51f5451b06e7834d3a5369f5d1997fc01ecb748a97c23579c55ff188a15";
    private static final X9ECParameters SM2_X9 = GMNamedCurves.getByName("sm2p256v1");
    private static final ECDomainParameters SM2_DOMAIN = new ECDomainParameters(
            SM2_X9.getCurve(), SM2_X9.getG(), SM2_X9.getN(), SM2_X9.getH());

    @Test
    void sm3MatchesGbt32905Examples() {
        // GB/T 32905-2016 附录A 示例1：消息 "abc"
        assertThat(new Sm3Service().digestHex("abc"))
                .isEqualTo("66c7f0f462eeedd9d1f2d46bdc10e4e24167c4875cf2f7a2297da02b8f4ba8e0");
        // 示例2：64 字节消息（"abcd"×16）
        assertThat(new Sm3Service().digestHex("abcd".repeat(16)))
                .isEqualTo("debe9ff92275b8a138604889c18e5a4d6fdb70e5387e5765293dcba39c0c5732");
    }

    @Test
    void sm3DigestOfEmptyInputIsDefinedAndStable() {
        // 空输入行为为本组件定义的输入契约（B6 任意字节语义），非 GB/T 32905 附录公开示例；
        // 钉"有定义且稳定"，不宣称标准出处（评审①P3-1 注释纠正）
        final SM3Digest digest = new SM3Digest();
        final byte[] out = new byte[32];
        digest.doFinal(out, 0);
        assertThat(toHex(out)).hasSize(64);
        assertThat(new Sm3Service().digestHex(new byte[0])).isEqualTo(toHex(out));
    }

    @Test
    void sm4SingleBlockMatchesGbt32907Example1() {
        final byte[] cipher = sm4EncryptBlock(GB_KEY, GB_KEY);
        // GB/T 32907-2016 附录A 示例1：密钥=明文=0123456789abcdef fedcba9876543210
        assertThat(toHex(cipher)).isEqualTo("681edf34d206965e86b3e94f536e4246");
    }

    @Test
    @Timeout(120)
    void sm4OneMillionIterationChainMatchesComputedValue() {
        // GB/T 32907-2016 附录A 示例2：X(i+1)=ENCRYPT(X(i))，X(0)=明文，迭代 1,000,000 次
        byte[] x = GB_KEY.clone();
        for (int i = 0; i < 1_000_000; i++) {
            x = sm4EncryptBlock(GB_KEY, x);
        }
        assertThat(toHex(x)).isEqualTo("595298c7c6fd271f0402f804c33d3f66");
    }

    private static byte[] sm4EncryptBlock(final byte[] key, final byte[] block) {
        final SM4Engine engine = new SM4Engine();
        engine.init(true, new KeyParameter(key));
        final byte[] out = new byte[16];
        engine.processBlock(block, 0, out, 0);
        return out;
    }

    private static byte[] hex(final String s) {
        final byte[] b = new byte[s.length() / 2];
        for (int i = 0; i < b.length; i++) {
            b[i] = (byte) Integer.parseInt(s.substring(i * 2, i * 2 + 2), 16);
        }
        return b;
    }

    private static String toHex(final byte[] b) {
        final StringBuilder s = new StringBuilder();
        for (final byte v : b) {
            s.append(String.format("%02x", v));
        }
        return s.toString();
    }

    @Test
    void sm4ComponentSelfConsistencyCheck() {
        // 评审④P3-1：仅钉组件自洽（密文可读回），非算法合规证据——合规正确性由上列标准向量用例提供
        final Sm4Service sm4 = new Sm4Service(new TestKeys());
        final byte[] envelope = sm4.encrypt(GB_KEY, TestKeys.KEY_REF);
        assertThat(sm4.decrypt(envelope, TestKeys.KEY_REF)).isEqualTo(GB_KEY.clone());
    }

    @Test
    void sm2AnchorSignatureIsDeterministic() {
        // A1：同一 (d, k, M) 两次签名逐字节一致（确定性成立，否则锚点无意义）
        assertThat(anchorSignature()).isEqualTo(anchorSignature());
    }

    @Test
    void sm2AnchorPublicKeyMatchesLockedValue() {
        // A2：公钥点 (x,y) 与锁定值逐字节一致（防曲线/参数漂移）
        assertThat(anchorPublicKeyHex()).isEqualTo(SM2_ANCHOR_PUBLIC_KEY_HEX);
    }

    @Test
    void sm2AnchorSignatureRMatchesLockedValue() {
        // A2：签名 r 与锁定值逐字节一致
        assertThat(anchorSignaturePart(0)).isEqualTo(SM2_ANCHOR_R_HEX);
    }

    @Test
    void sm2AnchorSignatureSMatchesLockedValue() {
        // A2：签名 s 与锁定值逐字节一致
        assertThat(anchorSignaturePart(1)).isEqualTo(SM2_ANCHOR_S_HEX);
    }

    @Test
    void sm2AnchorMessageDigestMatchesLockedValue() {
        // hifi §4.1 记录项：固定消息的 SM3 摘要（摘要本身即 GB/T 32905 定义域，非猜测值）
        assertThat(new Sm3Service().digestHex(SM2_ANCHOR_MESSAGE)).isEqualTo(SM2_ANCHOR_SM3_HEX);
    }

    @Test
    void sm2AnchorSignatureVerifiesThroughFacade() {
        // A3：生产门面 verify 对锚点签名/锁定公钥 == true（门面与锚点算法口径一致）
        assertThat(new Sm2Service().verify(
                SM2_ANCHOR_MESSAGE, anchorSignature(), SM2_ANCHOR_PUBLIC_KEY_HEX)).isTrue();
    }

    @Test
    void tamperedSm2AnchorSignatureIsRejected() {
        // A4：篡改 r 或 s 末字节（保持 DER 结构合法）→ verify == false（验签非恒真，防空断言）
        final Sm2Service service = new Sm2Service();
        assertThat(service.verify(SM2_ANCHOR_MESSAGE, signatureWithTamperedPart(0), SM2_ANCHOR_PUBLIC_KEY_HEX))
                .isFalse();
        assertThat(service.verify(SM2_ANCHOR_MESSAGE, signatureWithTamperedPart(1), SM2_ANCHOR_PUBLIC_KEY_HEX))
                .isFalse();
    }

    private static String anchorPublicKeyHex() {
        final BigInteger d = new BigInteger(1, hex(SM2_ANCHOR_D_HEX));
        return Hex.toHexString(SM2_DOMAIN.getG().multiply(d).normalize().getEncoded(false));
    }

    private static byte[] anchorSignature() {
        final BigInteger d = new BigInteger(1, hex(SM2_ANCHOR_D_HEX));
        final SM2Signer signer = new SM2Signer();
        // 固定 k：注入确定性随机数流（同一 (d, k, M) 必得同一 DER 签名）
        signer.init(true, new ParametersWithID(new ParametersWithRandom(
                new ECPrivateKeyParameters(d, SM2_DOMAIN), new DeterministicSecureRandom()),
                SM2_USER_ID_TEXT.getBytes(StandardCharsets.US_ASCII)));
        signer.update(SM2_ANCHOR_MESSAGE, 0, SM2_ANCHOR_MESSAGE.length);
        try {
            return signer.generateSignature();
        } catch (final CryptoException e) {
            throw new IllegalStateException("锚点签名生成失败", e);
        }
    }

    private static BigInteger[] anchorRs() {
        try {
            return StandardDSAEncoding.INSTANCE.decode(SM2_DOMAIN.getN(), anchorSignature());
        } catch (final IOException e) {
            throw new IllegalStateException("锚点签名解码失败", e);
        }
    }

    private static String anchorSignaturePart(final int index) {
        return Hex.toHexString(BigIntegers.asUnsignedByteArray(32, anchorRs()[index]));
    }

    private static byte[] signatureWithTamperedPart(final int index) {
        final BigInteger[] rs = anchorRs();
        final byte[] raw = BigIntegers.asUnsignedByteArray(32, rs[index]);
        raw[raw.length - 1] ^= 0x01;
        final BigInteger[] tampered = {rs[0], rs[1]};
        tampered[index] = new BigInteger(1, raw);
        try {
            return StandardDSAEncoding.INSTANCE.encode(SM2_DOMAIN.getN(), tampered[0], tampered[1]);
        } catch (final IOException e) {
            throw new IllegalStateException("篡改签名编码失败", e);
        }
    }

    /**
     * 测试侧确定性随机数流：同一实例调用序列固定，跨运行逐字节一致（使 SM2 签名 k 固定）。
     * 仅用于构造回归锚点，不参与任何生产密码运算（src/test 范围）。
     */
    private static final class DeterministicSecureRandom extends SecureRandom {

        private static final long serialVersionUID = 1L;
        private long counter;

        @Override
        public void nextBytes(final byte[] bytes) {
            int offset = 0;
            while (offset < bytes.length) {
                final byte[] block = sha256("CTDS-SM2-ANCHOR-STREAM-" + counter++);
                final int length = Math.min(block.length, bytes.length - offset);
                System.arraycopy(block, 0, bytes, offset, length);
                offset += length;
            }
        }

        private static byte[] sha256(final String seed) {
            try {
                return MessageDigest.getInstance("SHA-256").digest(seed.getBytes(StandardCharsets.US_ASCII));
            } catch (final NoSuchAlgorithmException e) {
                throw new IllegalStateException("SHA-256 不可用", e);
            }
        }
    }
}
