package com.omnilink.core.singbox

data class ChainHop(val name: String, val candidateNodeIds: List<String>)

/** Candidate pools are independently latency-tested; later hops are probed through the previously selected hop. */
data class ProxyChainProfile(
    val name: String = "自动测速链",
    val hops: List<ChainHop>,
    val testUrl: String = "https://www.gstatic.com/generate_204",
    /** Probe interval for the first hop. Later hops use laterHopInterval / 10m to reduce coupled re-selection. */
    val interval: String = "3m",
    val laterHopInterval: String = "5m",
    /** Hysteresis in milliseconds. */
    val tolerance: Int = 200,
    val interruptExistingConnections: Boolean = false
) {
    internal fun intervalForHop(index: Int): String = when {
        index <= 0 -> interval
        index == 1 -> laterHopInterval
        else -> "10m"
    }
}
