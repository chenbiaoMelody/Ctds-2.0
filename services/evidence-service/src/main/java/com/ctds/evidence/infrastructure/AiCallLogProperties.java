package com.ctds.evidence.infrastructure;

import org.springframework.boot.context.properties.ConfigurationProperties;

/**
 * AI 调用审计落库开关（WBS-3.10.5 / 规格 C-11.5A）：默认关闭 = 安全默认（零库写入，
 * 等效既有 NOOP 语义）；显式开启才写 {@code ai_call_log}。当前平台零真实 AI 调用，
 * 开启与否均无生产数据（诚实口径沿 V6"落库 ≠ 已生效"先例）。
 */
@ConfigurationProperties(prefix = "ctds.ai.call.log")
public class AiCallLogProperties {

    private boolean enabled = false;

    public boolean isEnabled() {
        return enabled;
    }

    public void setEnabled(final boolean enabled) {
        this.enabled = enabled;
    }
}
