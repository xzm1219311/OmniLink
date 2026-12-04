package com.omnilink.core.singbox

import io.nekohasekai.libbox.Libbox

/** Uses the embedded sing-box native library to validate generated JSON configs. */
object LibboxConfigValidator {
    fun validate(config: String): Result<Unit> = runCatching {
        Libbox.checkConfig(config)
    }
}
