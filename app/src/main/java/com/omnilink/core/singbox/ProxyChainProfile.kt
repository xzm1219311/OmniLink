package com.omnilink.core.singbox

data class ChainHop(val name: String, val candidateNodeIds: List<String>)

/** Candidate pools are independently latency-tested; each later hop is tested through the prior selected hop. */
data class ProxyChainProfile(
    val name: String = "自动测速链",
    val hops: List<ChainHop>,
    val testUrl: String = "https://www.gstatic.com/generate_204",
    val interval: String = "3m",
    val tolerance: Int = 50,
    val interruptExistingConnections: Boolean = true
)
