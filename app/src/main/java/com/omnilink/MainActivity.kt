package com.omnilink

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.platform.LocalContext
import com.omnilink.data.Node
import com.omnilink.data.NodeProtocol
import com.omnilink.data.NodeStore
import com.omnilink.parser.SubscriptionParser
import com.omnilink.parser.SubscriptionFetcher

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val store = NodeStore(applicationContext)
        setContent { OmniLinkApp(store) }
    }
}

@Composable
private fun OmniLinkApp(store: NodeStore) {
    var selected by remember { mutableStateOf("首页") }
    val nodes = remember { mutableStateListOf<Node>().apply { addAll(store.load()) } }
    var showImport by remember { mutableStateOf(false) }
    var showManual by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    var vpnPermissionStatus by remember { mutableStateOf("尚未请求系统 VPN 授权") }
    var importing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val vpnPermissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        vpnPermissionStatus = if (result.resultCode == Activity.RESULT_OK) "系统 VPN 授权已通过；代理内核尚未接入，暂不能转发流量。" else "系统 VPN 授权未完成。"
    }

    MaterialTheme(colorScheme = darkColorScheme()) {
        Scaffold(bottomBar = {
            NavigationBar {
                listOf("首页", "节点", "链路", "设置").forEach { item ->
                    NavigationBarItem(
                        selected = selected == item,
                        onClick = { selected = item },
                        icon = {
                            Icon(when (item) {
                                "节点" -> Icons.Default.Dns
                                "链路" -> Icons.Default.AccountTree
                                "设置" -> Icons.Default.Settings
                                else -> Icons.Default.Home
                            }, contentDescription = item)
                        },
                        label = { Text(item) }
                    )
                }
            }
        }) { padding ->
            LazyColumn(
                modifier = Modifier.fillMaxSize().padding(padding).padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                item {
                    Text("OmniLink", style = MaterialTheme.typography.headlineLarge)
                    Text("Android 代理客户端 · 核心功能开发阶段",
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                if (selected == "首页") {
                    item {
                        Card {
                            Column(Modifier.fillMaxWidth().padding(18.dp)) {
                                Text("连接状态", style = MaterialTheme.typography.titleMedium)
                                Spacer(Modifier.height(8.dp))
                                Text("尚未连接", style = MaterialTheme.typography.headlineMedium)
                                Text("当前版本尚未集成真实代理内核，暂不能转发网络流量。",
                                    color = MaterialTheme.colorScheme.error,
                                    style = MaterialTheme.typography.bodySmall)
                                Spacer(Modifier.height(8.dp))
                                Text(vpnPermissionStatus, style = MaterialTheme.typography.bodySmall)
                                Button(onClick = {
                                    val prepare = VpnService.prepare(context)
                                    if (prepare == null) vpnPermissionStatus = "系统 VPN 授权已通过；代理内核尚未接入，暂不能转发流量。"
                                    else vpnPermissionLauncher.launch(prepare)
                                }) { Text("请求系统 VPN 授权") }
                            }
                        }
                    }
                    item { Text("节点数量：${nodes.size}", style = MaterialTheme.typography.titleLarge) }
                    item { Button(onClick = { selected = "节点" }) { Text("管理节点") } }
                } else if (selected == "节点") {
                    item {
                        Text("节点管理", style = MaterialTheme.typography.titleLarge)
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Button(onClick = { showImport = true }) {
                                Icon(Icons.Default.ContentPaste, contentDescription = null)
                                Spacer(Modifier.width(6.dp)); Text("导入链接")
                            }
                            OutlinedButton(onClick = { showManual = true }) {
                                Icon(Icons.Default.Add, contentDescription = null)
                                Spacer(Modifier.width(6.dp)); Text("手动添加")
                            }
                        }
                    }
                    if (nodes.isEmpty()) {
                        item { Text("暂无节点。可以粘贴分享链接导入，或手动填写服务器信息。") }
                    } else {
                        items(nodes, key = { it.id }) { node ->
                            Card {
                                ListItem(
                                    headlineContent = { Text(node.name) },
                                    supportingContent = { Text("${node.protocol.name} · ${node.server}:${node.port} · ${node.status}") },
                                    leadingContent = { Icon(Icons.Default.Dns, contentDescription = null) },
                                    trailingContent = {
                                        IconButton(onClick = {
                                            nodes.remove(node)
                                            store.save(nodes)
                                        }) { Icon(Icons.Default.Delete, contentDescription = "删除节点") }
                                    }
                                )
                            }
                        }
                    }
                } else {
                    item { Text(selected, style = MaterialTheme.typography.titleLarge) }
                    item { Text(if (selected == "链路") "链式代理将在内核适配完成后接入。" else "设置功能将在后续阶段接入。") }
                }
                if (message != null) {
                    item { Text(message!!, color = MaterialTheme.colorScheme.error) }
                }
            }
        }
    }

    if (showImport) {
        ImportNodeDialog(
            onDismiss = { showImport = false },
            importing = importing,
            onImport = { raw ->
                scope.launch {
                    importing = true
                    val result = withContext(Dispatchers.IO) {
                        val value = raw.trim()
                        val content = if (value.startsWith("https://", ignoreCase = true)) {
                            SubscriptionFetcher.fetch(value)
                        } else {
                            Result.success(value)
                        }
                        content.map(SubscriptionParser::parse)
                    }
                    result.onSuccess { parsed ->
                        var added = 0
                        parsed.nodes.forEach { node ->
                            if (nodes.none { it.id == node.id }) { nodes.add(node); added++ }
                        }
                        if (added > 0) store.save(nodes)
                        message = "识别格式：${parsed.format}；新增 ${added} 个，跳过 ${parsed.skippedCount} 个，失败 ${parsed.failedCount} 个" +
                            (parsed.errors.firstOrNull()?.let { "；首个错误：${it.reason}" } ?: "") +
                            (parsed.skipped.firstOrNull()?.let { "；跳过原因：${it.reason}" } ?: "")
                    }.onFailure {
                        message = "订阅获取失败：${it.message ?: "未知错误"}"
                    }
                    importing = false
                    showImport = false
                }
            }
        )
    }

    if (showManual) {
        ManualNodeDialog(
            onDismiss = { showManual = false },
            onSave = { node ->
                nodes.add(node)
                store.save(nodes)
                message = "已保存节点：${node.name}"
                showManual = false
            }
        )
    }
}

@Composable
private fun ImportNodeDialog(importing: Boolean, onDismiss: () -> Unit, onImport: (String) -> Unit) {
    var text by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("导入节点链接") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("支持 HTTPS 订阅网址、Clash/Mihomo YAML、sing-box JSON、SIP008、Base64 URI 订阅和多行节点链接。")
                OutlinedTextField(value = text, onValueChange = { text = it },
                    label = { Text("粘贴分享链接") }, minLines = 4, maxLines = 8)
            }
        },
        confirmButton = { TextButton(onClick = { onImport(text) }, enabled = text.isNotBlank() && !importing) { Text(if (importing) "获取中…" else "导入") } },
        dismissButton = { TextButton(onClick = onDismiss, enabled = !importing) { Text("取消") } }
    )
}

@Composable
private fun ManualNodeDialog(onDismiss: () -> Unit, onSave: (Node) -> Unit) {
    val choices = listOf("VLESS", "VMESS", "TROJAN", "SHADOWSOCKS", "SOCKS5", "HTTP")
    var protocol by remember { mutableStateOf("VLESS") }
    var expanded by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf("") }
    var server by remember { mutableStateOf("") }
    var portText by remember { mutableStateOf("") }
    var credential by remember { mutableStateOf("") }
    var cipher by remember { mutableStateOf("chacha20-ietf-poly1305") }
    var error by remember { mutableStateOf<String?>(null) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("手动添加节点") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Box {
                    OutlinedButton(onClick = { expanded = true }) { Text("协议：$protocol") }
                    DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                        choices.forEach { value -> DropdownMenuItem(text = { Text(value) }, onClick = { protocol = value; expanded = false }) }
                    }
                }
                OutlinedTextField(name, { name = it }, label = { Text("名称（可选）") }, singleLine = true)
                OutlinedTextField(server, { server = it }, label = { Text("服务器地址") }, singleLine = true)
                OutlinedTextField(portText, { portText = it.filter(Char::isDigit) }, label = { Text("端口") }, singleLine = true)
                OutlinedTextField(credential, { credential = it }, label = { Text(if (protocol == "VLESS" || protocol == "VMESS") "UUID" else "密码") }, singleLine = true)
                if (protocol == "SHADOWSOCKS") OutlinedTextField(cipher, { cipher = it }, label = { Text("加密方式") }, singleLine = true)
                if (error != null) Text(error!!, color = MaterialTheme.colorScheme.error)
            }
        },
        confirmButton = {
            TextButton(onClick = {
                val port = portText.toIntOrNull()
                if (server.isBlank() || port == null || port !in 1..65535) { error = "请填写有效的服务器地址和 1–65535 端口"; return@TextButton }
                val kind = NodeProtocol.valueOf(protocol)
                val node = Node(
                    id = "${kind.name.lowercase()}-${server.lowercase()}-$port-${credential.hashCode()}",
                    name = name.ifBlank { server }, protocol = kind, server = server.trim(), port = port!!,
                    uuid = if (kind == NodeProtocol.VLESS || kind == NodeProtocol.VMESS) credential.takeIf(String::isNotBlank) else null,
                    password = if (kind != NodeProtocol.VLESS && kind != NodeProtocol.VMESS) credential.takeIf(String::isNotBlank) else null,
                    cipher = if (kind == NodeProtocol.SHADOWSOCKS) cipher else null
                )
                onSave(node)
            }) { Text("保存") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("取消") } }
    )
}
