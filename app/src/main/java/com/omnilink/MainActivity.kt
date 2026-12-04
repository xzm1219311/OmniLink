package com.omnilink

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.omnilink.data.Node
import com.omnilink.data.NodeProtocol

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { OmniLinkApp() }
    }
}

@Composable
private fun OmniLinkApp() {
    var selected by remember { mutableStateOf("首页") }
    val nodes = remember {
        listOf(
            Node("demo-vless", "示例 VLESS 节点", NodeProtocol.VLESS, "未配置", 0),
            Node("demo-socks", "示例 SOCKS5 节点", NodeProtocol.SOCKS5, "未配置", 0)
        )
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
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                item {
                    Text("OmniLink", style = MaterialTheme.typography.headlineLarge)
                    Text("全能代理 · Android", color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                item {
                    Card {
                        Column(Modifier.fillMaxWidth().padding(20.dp)) {
                            Text("连接状态", style = MaterialTheme.typography.titleMedium)
                            Spacer(Modifier.height(8.dp))
                            Text("尚未连接", style = MaterialTheme.typography.headlineMedium)
                            Spacer(Modifier.height(12.dp))
                            Button(onClick = { }) {
                                Icon(Icons.Default.PowerSettingsNew, contentDescription = null)
                                Spacer(Modifier.width(8.dp))
                                Text("连接功能开发中")
                            }
                        }
                    }
                }
                item { Text(if (selected == "首页") "功能概览" else selected, style = MaterialTheme.typography.titleLarge) }
                item { FeatureCard("多内核架构", "统一适配接口，逐步接入 sing-box、Xray、Mihomo") }
                item { FeatureCard("跨协议链式代理", "图形化构建多跳链路；每一跳都需要单独验证") }
                item { FeatureCard("节点与订阅", "节点模型和解析入口已建立，订阅管理将在后续阶段实现") }
                item {
                    Text("节点模型预览", style = MaterialTheme.typography.titleMedium)
                    nodes.forEach { node ->
                        ListItem(
                            headlineContent = { Text(node.name) },
                            supportingContent = { Text("${node.protocol.name} · ${node.status}") },
                            leadingContent = { Icon(Icons.Default.Dns, contentDescription = null) }
                        )
                    }
                }
                item {
                    Text("当前版本是工程骨架，不包含可用代理内核或真实流量转发。",
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodySmall)
                }
            }
        }
    }
}

@Composable
private fun FeatureCard(title: String, detail: String) {
    Card {
        Column(Modifier.fillMaxWidth().padding(16.dp)) {
            Text(title, style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(4.dp))
            Text(detail, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
