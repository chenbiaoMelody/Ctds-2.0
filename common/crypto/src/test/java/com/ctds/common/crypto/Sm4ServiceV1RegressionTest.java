package com.ctds.common.crypto;

import static org.assertj.core.api.Assertions.assertThat;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.Base64;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

/**
 * SM4 v1 信封回归（WBS-4.3.3 hifi §4.2，Q5-A；补齐 docs/designs/WBS-2.6.3-hifi.md:93 点名但仓库缺失的测试）：
 * B1 版式与总长、B2 解密回原文、B3 随机 IV 生效、B4 v1↔v2 差异仅为 4B 密钥版本段。
 * 本地文件密钥路径（LocalFileKeyProvider）产 v1 信封，语义见 {@link CipherEnvelope}。
 */
class Sm4ServiceV1RegressionTest {

    private static final String KEY_REF = "regression-v1";
    private static final byte[] PLAINTEXT = "v1 信封回归样本".getBytes(StandardCharsets.UTF_8);

    @TempDir
    Path tempDir;

    @Test
    void v1EnvelopeLayoutAndLength() throws IOException {
        // B1：magic=CTSE、第 5 字节版本=0x01、总长 = 4+1+12+明文长+16（GCM 标签）
        final byte[] envelope = localSm4().encrypt(PLAINTEXT, KEY_REF);
        assertThat(new String(envelope, 0, CipherEnvelope.MAGIC.length, StandardCharsets.US_ASCII))
                .isEqualTo("CTSE");
        assertThat(envelope[CipherEnvelope.MAGIC.length]).isEqualTo(CipherEnvelope.VERSION_V1);
        assertThat(envelope.length)
                .isEqualTo(4 + 1 + CipherEnvelope.IV_LEN + PLAINTEXT.length + CipherEnvelope.TAG_LEN);
        assertThat(CipherEnvelope.headerValid(envelope)).isTrue();
        assertThat(CipherEnvelope.headerLenOf(envelope)).isEqualTo(CipherEnvelope.HEADER_LEN);
        assertThat(CipherEnvelope.keyVersionOf(envelope)).isEqualTo(-1);
    }

    @Test
    void v1EnvelopeRoundTripsExactly() throws IOException {
        // B2：v1 信封 decrypt 回原文逐字节一致
        final Sm4Service sm4 = localSm4();
        assertThat(sm4.decrypt(sm4.encrypt(PLAINTEXT, KEY_REF), KEY_REF)).isEqualTo(PLAINTEXT);
    }

    @Test
    void eachEncryptionUsesFreshIvAndBody() throws IOException {
        // B3：同一明文两次加密 → IV 段互异、body 互异（随机 IV 生效）
        final Sm4Service sm4 = localSm4();
        final byte[] first = sm4.encrypt(PLAINTEXT, KEY_REF);
        final byte[] second = sm4.encrypt(PLAINTEXT, KEY_REF);
        final int ivOffset = CipherEnvelope.MAGIC.length + 1;
        assertThat(Arrays.copyOfRange(first, ivOffset, ivOffset + CipherEnvelope.IV_LEN))
                .isNotEqualTo(Arrays.copyOfRange(second, ivOffset, ivOffset + CipherEnvelope.IV_LEN));
        assertThat(Arrays.copyOfRange(first, CipherEnvelope.HEADER_LEN, first.length))
                .isNotEqualTo(Arrays.copyOfRange(second, CipherEnvelope.HEADER_LEN, second.length));
    }

    @Test
    void v1AndV2DifferOnlyByFourByteKeyVersionSegment() throws IOException {
        // B4：v2 = magic4 + ver1 + 密钥版本4 + IV12 + body；去掉 4B 版本段后与 v1 逐字节一致
        final byte[] v1 = localSm4().encrypt(PLAINTEXT, KEY_REF);
        final byte[] v2 = new Sm4Service(new SingleVersionKeys()).encrypt(PLAINTEXT, KEY_REF);

        // 端到端：版本位、头部长度、总长差、密钥版本号
        assertThat(v1[CipherEnvelope.MAGIC.length]).isEqualTo(CipherEnvelope.VERSION_V1);
        assertThat(v2[CipherEnvelope.MAGIC.length]).isEqualTo(CipherEnvelope.VERSION_V2);
        assertThat(CipherEnvelope.headerLenOf(v1)).isEqualTo(CipherEnvelope.HEADER_LEN);
        assertThat(CipherEnvelope.headerLenOf(v2)).isEqualTo(CipherEnvelope.HEADER_LEN_V2);
        assertThat(v2.length).isEqualTo(v1.length + CipherEnvelope.KEY_VERSION_LEN);
        assertThat(CipherEnvelope.keyVersionOf(v1)).isEqualTo(-1);
        assertThat(CipherEnvelope.keyVersionOf(v2)).isEqualTo(1);

        // 构造侧逐字节对照：同一 IV + 同一 body 分别构造 v1 / v2
        final byte[] iv = CipherEnvelope.ivOf(v1);
        final byte[] body = CipherEnvelope.bodyOf(v1);
        final byte[] constructedV1 = CipherEnvelope.build(iv, body);
        final byte[] constructedV2 = CipherEnvelope.buildV2(iv, 1, body);
        // 反证 ivOf / bodyOf / build 三者自洽（构造结果与原信封逐字节相同）
        assertThat(constructedV1).isEqualTo(v1);
        // 去掉 v2 的 4B 密钥版本段后，IV 段 + body（密文 + GCM 标签）与 v1 逐字节一致
        final int v1IvOffset = CipherEnvelope.HEADER_LEN - CipherEnvelope.IV_LEN;
        final int v2IvOffset = CipherEnvelope.HEADER_LEN_V2 - CipherEnvelope.IV_LEN;
        assertThat(Arrays.copyOfRange(constructedV2, v2IvOffset, constructedV2.length))
                .isEqualTo(Arrays.copyOfRange(constructedV1, v1IvOffset, constructedV1.length));
        // 魔数段相同、版本位不同（差异仅此两处 + 4B 版本段）
        assertThat(Arrays.copyOfRange(constructedV2, 0, CipherEnvelope.MAGIC.length))
                .isEqualTo(Arrays.copyOfRange(constructedV1, 0, CipherEnvelope.MAGIC.length));
    }

    private Sm4Service localSm4() throws IOException {
        final Path keyFile = tempDir.resolve("regression.keys");
        Files.writeString(keyFile,
                KEY_REF + "=" + Base64.getEncoder().encodeToString(TestKeys.KEY_16) + System.lineSeparator(),
                StandardCharsets.UTF_8);
        return new Sm4Service(LocalFileKeyProvider.fromFile(keyFile));
    }

    /** 单版本内存密钥源：走版本化路径产出 v2 信封（仅用于 B4 结构对照，非生产实现）。 */
    private static final class SingleVersionKeys implements VersionedKeyProvider {

        @Override
        public byte[] sm4Key(final String keyRef) {
            return TestKeys.KEY_16.clone();
        }

        @Override
        public byte[] sm4Key(final String keyRef, final int version) {
            return TestKeys.KEY_16.clone();
        }

        @Override
        public int currentVersion(final String keyRef) {
            return 1;
        }
    }
}
