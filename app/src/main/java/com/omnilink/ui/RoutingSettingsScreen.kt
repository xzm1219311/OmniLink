package com.omnilink.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.omnilink.core.singbox.RoutingMode
import com.omnilink.core.singbox.RoutingPolicy

@Composable
fun RoutingSettingsScreen(policy: RoutingPolicy, onPolicyChange: (RoutingPolicy) -> Unit) {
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
                RoutingMode.GLOBAL_PROXY -> "所有应用流量经代理链；DNS 查询也经代理。"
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
                Text("使用 sing-box 远程 geoip/geosite 规则集", style = MaterialTheme.typography.bodySmall)
            }
            Switch(
                checked = policy.chinaDirect,
                enabled = policy.mode == RoutingMode.RULE,
                onCheckedChange = { onPolicyChange(policy.copy(chinaDirect = it)) }
            )
        }
        Text("自定义域名、IP/CIDR 和应用分流规则接口已在配置层预留，编辑界面后续接入。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
