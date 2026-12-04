package com.omnilink.core

/** Empty until real, licensed core integrations are added and tested. */
class AdapterRegistry(adapters: List<CoreAdapter> = emptyList()) {
    private val byKind = adapters.associateBy { it.kind }
    fun get(kind: CoreKind): CoreAdapter? = byKind[kind]
    fun availableKinds(): Set<CoreKind> = byKind.keys
}
