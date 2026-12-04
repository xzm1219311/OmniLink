package com.omnilink.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Add
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import android.content.Intent
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.omnilink.core.singbox.RoutingAction
import com.omnilink.core.singbox.RoutingMatchType
import com.omnilink.core.singbox.RoutingMode
import com.omnilink.core.singbox.RoutingPolicy
import com.omnilink.core.singbox.RoutingRule
import com.omnilink.core.singbox.SingBoxRoutingBuilder

private data class InstalledAppChoice(val packageName: String, val label: String)

@Composable
fun RoutingSettingsScreen(policy: RoutingPolicy, onPolicyChange: (RoutingPolicy) -> Unit) {
    val context = LocalContext.current
    val installedApps = remember(context) {
        val packageManager = context.packageManager
        val launcherIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        @Suppress("DEPRECATION")
        packageManager.queryIntentActivities(launcherIntent, 0)
            .mapNotNull { info ->
                val packageName = info.activityInfo?.packageName ?: return@mapNotNull null
                InstalledAppChoice(packageName, info.loadLabel(packageManager).toString())
            }
            .distinctBy { it.packageName }
            .sortedBy { it.label.lowercase() }
    }
    var choosingApp by remember { mutableStateOf(false) }
    var appSearch by remember { mutableStateOf("") }
    var addingRule by remember { mutableStateOf(false) }
    var draftValue by remember { mutableStateOf("") }
    var draftType by remember { mutableStateOf(RoutingMatchType.DOMAIN_SUFFIX) }
    var draftAction by remember { mutableStateOf(RoutingAction.PROXY) }
    var validationError by remember { mutableStateOf<String?>(null) }

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("路由设置", style = MaterialTheme.typography.titleLarge)
        Text("选择应用流量的默认走向。修改后，下次启动代理时生效。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(
                selected = policy.mode == RoutingMode.GLOBAL_PROXY,
                onClick = { onPolicyChange(policy.copy(mode = RoutingMode.GLOBAL_PROXY)) },
                label = { Text("全局代理") }
            )
            FilterChip(
                selected = policy.mode == RoutingMode.RULE,
                onClick = { onPolicyChange(policy.copy(mode = RoutingMode.RULE)) },
                label = { Text("规则分流") }
            )
            FilterChip(
                selected = policy.mode == RoutingMode.GLOBAL_DIRECT,
                onClick = { onPolicyChange(policy.copy(mode = RoutingMode.GLOBAL_DIRECT)) },
                label = { Text("全局直连") }
            )
        }
        Text(
            when (policy.mode) {
                RoutingMode.GLOBAL_PROXY -> "所有应用流量经代理链；普通 DNS 查询也经代理。"
                RoutingMode.RULE -> "中国大陆及局域网目标直连，其余流量经代理；私有网段默认直连。"
                RoutingMode.GLOBAL_DIRECT -> "所有应用流量和 DNS 查询均直连。"
            },
            style = MaterialTheme.typography.bodyMedium
        )
        Spacer(Modifier.height(4.dp))
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("私有网段直连")
                Text("局域网、内网地址不经过代理", style = MaterialTheme.typography.bodySmall)
            }
            Switch(
                checked = policy.bypassPrivateNetworks,
                enabled = policy.mode == RoutingMode.RULE,
                onCheckedChange = { onPolicyChange(policy.copy(bypassPrivateNetworks = it)) }
            )
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("中国大陆规则直连")
                Text("使用 sing-box 远程 geoip/geosite 规则集；对应域名 DNS 也直连", style = MaterialTheme.typography.bodySmall)
            }
            Switch(
                checked = policy.chinaDirect,
                enabled = policy.mode == RoutingMode.RULE,
                onCheckedChange = { onPolicyChange(policy.copy(chinaDirect = it)) }
            )
        }

        Spacer(Modifier.height(4.dp))
        Text("自定义分流规则", style = MaterialTheme.typography.titleMedium)
        Text("规则按列表顺序优先匹配，仅在规则分流模式生效。", style = MaterialTheme.typography.bodySmall)
        OutlinedButton(
            enabled = policy.mode == RoutingMode.RULE,
            onClick = {
                draftValue = ""
                draftType = RoutingMatchType.DOMAIN_SUFFIX
                draftAction = RoutingAction.PROXY
                validationError = null
                addingRule = true
            }
        ) {
            Icon(Icons.Default.Add, contentDescription = null)
            Text("添加规则")
        }
        if (policy.customRules.isEmpty()) {
            Text("尚未添加自定义规则", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else {
            policy.customRules.forEachIndexed { index, rule ->
                ListItem(
                    headlineContent = { Text("${matchTypeLabel(rule.matchType)} · ${rule.value}") },
                    supportingContent = { Text(if (rule.action == RoutingAction.PROXY) "走代理" else "直连") },
                    trailingContent = {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Switch(
                                checked = rule.enabled,
                                onCheckedChange = { enabled ->
                                    onPolicyChange(policy.copy(customRules = policy.customRules.mapIndexed { i, current ->
                                        if (i == index) current.copy(enabled = enabled) else current
                                    }))
                                }
                            )
                            IconButton(onClick = {
                                onPolicyChange(policy.copy(customRules = policy.customRules.filterIndexed { i, _ -> i != index }))
                            }) {
                                Icon(Icons.Default.Delete, contentDescription = "删除规则")
                            }
                        }
                    }
                )
            }
        }
    }

    if (choosingApp) {
        AlertDialog(
            onDismissRequest = { choosingApp = false; addingRule = true },
            title = { Text("选择已安装应用") },
            text = {
                val visibleApps = installedApps.filter { app ->
                    app.label.contains(appSearch, ignoreCase = true) ||
                        app.packageName.contains(appSearch, ignoreCase = true)
                }
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = appSearch,
                        onValueChange = { appSearch = it },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        label = { Text("搜索应用名称或包名") }
                    )
                    if (visibleApps.isEmpty()) {
                        Text(if (installedApps.isEmpty()) "没有找到可选择的应用" else "没有匹配的应用")
                    } else {
                        LazyColumn(Modifier.fillMaxWidth().heightIn(max = 360.dp)) {
                            items(visibleApps, key = { it.packageName }) { app ->
                                ListItem(
                                    headlineContent = { Text(app.label) },
                                    supportingContent = { Text(app.packageName) },
                                    modifier = Modifier.clickable {
                                        draftValue = app.packageName
                                        validationError = null
                                        choosingApp = false
                                        addingRule = true
                                    }
                                )
                            }
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { choosingApp = false; addingRule = true }) { Text("返回规则") }
            }
        )
    }

    if (addingRule) {
        AlertDialog(
            onDismissRequest = { addingRule = false },
            title = { Text("添加分流规则") },
            text = {
                Column(
                    modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Text("匹配类型", style = MaterialTheme.typography.labelLarge)
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        FilterChip(selected = draftType == RoutingMatchType.DOMAIN, onClick = { draftType = RoutingMatchType.DOMAIN }, label = { Text("完整域名") })
                        FilterChip(selected = draftType == RoutingMatchType.DOMAIN_SUFFIX, onClick = { draftType = RoutingMatchType.DOMAIN_SUFFIX }, label = { Text("域名后缀") })
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        FilterChip(selected = draftType == RoutingMatchType.IP_CIDR, onClick = { draftType = RoutingMatchType.IP_CIDR }, label = { Text("IP/CIDR") })
                        FilterChip(selected = draftType == RoutingMatchType.PACKAGE_NAME, onClick = { draftType = RoutingMatchType.PACKAGE_NAME }, label = { Text("应用包名") })
                    }
                    OutlinedTextField(
                        value = draftValue,
                        onValueChange = { draftValue = it; validationError = null },
                        label = { Text(when (draftType) {
                            RoutingMatchType.DOMAIN -> "完整域名"
                            RoutingMatchType.DOMAIN_SUFFIX -> "域名后缀"
                            RoutingMatchType.IP_CIDR -> "IP 或 CIDR"
                            RoutingMatchType.PACKAGE_NAME -> "Android 应用包名"
                        }) },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    if (draftType == RoutingMatchType.PACKAGE_NAME) {
                        TextButton(onClick = { appSearch = ""; addingRule = false; choosingApp = true }) {
                            Text("从已安装应用中选择")
                        }
                    }
                    Text("匹配后", style = MaterialTheme.typography.labelLarge)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        FilterChip(selected = draftAction == RoutingAction.PROXY, onClick = { draftAction = RoutingAction.PROXY }, label = { Text("走代理") })
                        FilterChip(selected = draftAction == RoutingAction.DIRECT, onClick = { draftAction = RoutingAction.DIRECT }, label = { Text("直连") })
                    }
                    validationError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                }
            },
            confirmButton = {
                TextButton(enabled = draftValue.isNotBlank(), onClick = {
                    val next = policy.copy(customRules = policy.customRules + RoutingRule(draftType, draftValue.trim(), draftAction))
                    val validation = runCatching { SingBoxRoutingBuilder.build(next) }
                    if (validation.isSuccess) {
                        onPolicyChange(next)
                        addingRule = false
                        validationError = null
                    } else {
                        validationError = validation.exceptionOrNull()?.message ?: "规则格式无效"
                    }
                }) { Text("添加") }
            },
            dismissButton = {
                TextButton(onClick = { addingRule = false }) { Text("取消") }
            }
        )
    }
}

private fun matchTypeLabel(type: RoutingMatchType): String = when (type) {
    RoutingMatchType.DOMAIN -> "域名"
    RoutingMatchType.DOMAIN_SUFFIX -> "域名后缀"
    RoutingMatchType.IP_CIDR -> "IP/CIDR"
    RoutingMatchType.PACKAGE_NAME -> "应用"
}
