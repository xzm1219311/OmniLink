package com.omnilink.chain

import org.junit.Assert.assertTrue
import org.junit.Test

class ChainValidatorTest {
    @Test fun rejectsSingleHop() {
        val chain = ProxyChain("c1", "test", listOf(ChainHop("h1", "n1", "sing-box", "out1")))
        assertTrue(ChainValidator.validate(chain) is ChainValidation.Invalid)
    }
    @Test fun acceptsTwoConfiguredHops() {
        val chain = ProxyChain("c1", "test", listOf(
            ChainHop("h1", "n1", "sing-box", "out1"),
            ChainHop("h2", "n2", "sing-box", "out2")
        ))
        assertTrue(ChainValidator.validate(chain) is ChainValidation.Valid)
    }
}
