package com.omnilink.chain

data class ChainHop(val id: String, val nodeId: String, val coreId: String, val outboundTag: String)
data class ProxyChain(val id: String, val name: String, val hops: List<ChainHop>)

sealed interface ChainValidation {
    data object Valid : ChainValidation
    data class Invalid(val message: String) : ChainValidation
}

object ChainValidator {
    fun validate(chain: ProxyChain): ChainValidation {
        if (chain.hops.size < 2) return ChainValidation.Invalid("链式代理至少需要两跳")
        if (chain.hops.any { it.nodeId.isBlank() || it.coreId.isBlank() })
            return ChainValidation.Invalid("每一跳都必须指定节点和内核")
        if (chain.hops.map { it.id }.distinct().size != chain.hops.size)
            return ChainValidation.Invalid("链路跳点 ID 不能重复")
        return ChainValidation.Valid
    }
}
