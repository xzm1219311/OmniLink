package com.omnilink.core

import com.omnilink.data.Node

enum class CoreKind { SING_BOX, XRAY, MIHOMO, OPENVPN, OPENCONNECT }

data class CoreCapabilities(
    val protocols: Set<String>,
    val supportsOutboundDetour: Boolean,
    val supportsTun: Boolean
)

interface CoreAdapter {
    val kind: CoreKind
    val capabilities: CoreCapabilities
    suspend fun validate(node: Node): CoreValidation
    suspend fun start(config: String): CoreStartResult
    suspend fun stop()
}

sealed interface CoreValidation {
    data object Supported : CoreValidation
    data class Unsupported(val reason: String) : CoreValidation
}

sealed interface CoreStartResult {
    data object Starting : CoreStartResult
    data object Started : CoreStartResult
    data class Failed(val reason: String) : CoreStartResult
}
