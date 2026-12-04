package com.omnilink.ui

import android.net.Uri
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.omnilink.data.Node
import com.omnilink.data.NodeStore
import com.omnilink.data.SubscriptionProfile
import com.omnilink.data.SubscriptionStore
import com.omnilink.data.WallpaperSettings
import com.omnilink.subscription.SubscriptionRefreshResult
import com.omnilink.parser.SubscriptionUrlPolicy
import com.omnilink.subscription.SubscriptionUpdater
import com.omnilink.subscription.SubscriptionNodeMerger
import kotlinx.coroutines.launch
import java.util.UUID

@Composable
fun SubscriptionManagerScreen(
    subscriptionStore: SubscriptionStore,
    nodeStore: NodeStore,
    onNodesUpdated: (List<Node>) -> Unit,
    wallpaperSettings: WallpaperSettings,
    onWallpaperChange: (WallpaperSettings) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val initialProfileLoad = remember { runCatching { subscriptionStore.load() } }
    var profiles by remember { mutableStateOf(initialProfileLoad.getOrDefault(emptyList())) }
    var profileStoreError by remember { mutableStateOf(initialProfileLoad.exceptionOrNull()?.message) }
    var adding by remember { mutableStateOf(false) }
    var draftName by remember { mutableStateOf("") }
    var draftUrl by remember { mutableStateOf("") }
    var draftAutoUpdate by remember { mutableStateOf(true) }
    var draftInterval by remember { mutableIntStateOf(60) }
    var busyIds by remember { mutableStateOf<Set<String>>(emptySet()) }
    var error by remember { mutableStateOf<String?>(null) }
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                runCatching { subscriptionStore.load() }
                    .onSuccess { profiles = it; profileStoreError = null }
                    .onFailure { profileStoreError = it.message ?: "订阅存储不可用" }
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    fun saveProfiles(next: List<SubscriptionProfile>) {
        runCatching { subscriptionStore.save(next) }
            .onSuccess { profiles = next; profileStoreError = null }
            .onFailure { profileStoreError = it.message ?: "订阅保存失败" }
    }

    fun refresh(profile: SubscriptionProfile) {
        if (profileStoreError != null) return
        scope.launch {
            busyIds = busyIds + profile.id
            try {
                when (val result = SubscriptionUpdater.refresh(context, profile)) {
                    is SubscriptionRefreshResult.Success -> {
                        profiles = subscriptionStore.load()
                        onNodesUpdated(nodeStore.load())
                    }
                    is SubscriptionRefreshResult.Failure -> {
                        SubscriptionUpdater.markFailure(context, profile, result.reason)
                        profiles = subscriptionStore.load()
                    }
                }
            } catch (error: Exception) {
                runCatching { SubscriptionUpdater.markFailure(context, profile, error.message ?: "更新异常") }
                runCatching { subscriptionStore.load() }
                    .onSuccess { profiles = it; profileStoreError = null }
                    .onFailure { profileStoreError = it.message ?: "订阅存储不可用" }
            } finally {
                busyIds = busyIds - profile.id
            }
        }
    }

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("订阅管理", style = MaterialTheme.typography.titleLarge)
        Text("订阅地址使用 Android Keystore 加密保存。自动更新由系统后台任务执行，通常需要网络可用和省电策略允许。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Card(Modifier.fillMaxWidth()) {
            Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("订阅页背景壁纸", style = MaterialTheme.typography.titleSmall)
                if (wallpaperSettings.items.isEmpty()) {
                    Text("尚未添加壁纸，请先到「壁纸」页面选择照片或视频。", style = MaterialTheme.typography.bodySmall)
                } else {
                    val index = wallpaperSettings.selectedIndex.coerceIn(0, wallpaperSettings.items.lastIndex)
                    val current = wallpaperSettings.items[index]
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        IconButton(
                            enabled = wallpaperSettings.items.size > 1,
                            onClick = {
                                val next = (index - 1 + wallpaperSettings.items.size) % wallpaperSettings.items.size
                                onWallpaperChange(wallpaperSettings.copy(selectedIndex = next))
                            }
                        ) { Icon(Icons.Default.ChevronLeft, contentDescription = "上一张壁纸") }
                        Column(Modifier.weight(1f)) {
                            Text("第 ${index + 1} / ${wallpaperSettings.items.size} 项")
                            Text(if (current.isVideo) "视频壁纸" else "照片壁纸", style = MaterialTheme.typography.bodySmall)
                        }
                        IconButton(
                            enabled = wallpaperSettings.items.size > 1,
                            onClick = {
                                val next = (index + 1) % wallpaperSettings.items.size
                                onWallpaperChange(wallpaperSettings.copy(selectedIndex = next))
                            }
                        ) { Icon(Icons.Default.ChevronRight, contentDescription = "下一张壁纸") }
                    }
                }
            }
        }
        profileStoreError?.let { Text("订阅存储保护：$it", color = MaterialTheme.colorScheme.error) }
        Button(onClick = {
            draftName = ""
            draftUrl = ""
            draftAutoUpdate = true
            draftInterval = 60
            error = null
            adding = true
        }, enabled = profileStoreError == null) {
            Icon(Icons.Default.Add, contentDescription = null)
            Text("添加订阅")
        }
        if (profiles.isEmpty()) {
            Text("尚未保存订阅。可添加 HTTPS 订阅地址并手动更新。")
        } else {
            profiles.forEach { profile ->
                Card(Modifier.fillMaxWidth()) {
                    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(profile.name, style = MaterialTheme.typography.titleMedium)
                        Text(
                            Uri.parse(profile.url).host ?: "HTTPS 订阅",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        Text(profile.lastStatus, style = MaterialTheme.typography.bodySmall)
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                IconButton(onClick = { refresh(profile) }, enabled = profile.id !in busyIds && profileStoreError == null) {
                                    Icon(Icons.Default.Refresh, contentDescription = "立即更新")
                                }
                                TextButton(onClick = {
                                    val remainingProfiles = profiles.filterNot { it.id == profile.id }
                                    runCatching { subscriptionStore.save(remainingProfiles) }
                                        .onSuccess {
                                            profiles = remainingProfiles
                                            profileStoreError = null
                                            runCatching {
                                                val detached = SubscriptionNodeMerger.detach(nodeStore.load(), profile.id)
                                                nodeStore.save(detached)
                                                onNodesUpdated(detached)
                                            }.onFailure { profileStoreError = it.message ?: "节点数据不可用，订阅已移除但节点未整理" }
                                        }
                                        .onFailure { profileStoreError = it.message ?: "订阅移除失败" }
                                }, enabled = profileStoreError == null) {
                                    Icon(Icons.Default.Delete, contentDescription = null)
                                    Text("移除订阅")
                                }
                            }
                            Switch(
                                checked = profile.autoUpdate,
                                enabled = profileStoreError == null,
                                onCheckedChange = { enabled ->
                                    saveProfiles(profiles.map { if (it.id == profile.id) it.copy(autoUpdate = enabled) else it })
                                }
                            )
                        }
                        Text("自动更新间隔", style = MaterialTheme.typography.labelMedium)
                        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            listOf(15, 30, 60, 360).forEach { minutes ->
                                FilterChip(
                                    selected = profile.intervalMinutes == minutes,
                                    onClick = {
                                        saveProfiles(profiles.map { if (it.id == profile.id) it.copy(intervalMinutes = minutes) else it })
                                    },
                                    label = { Text(if (minutes < 60) "${minutes}分钟" else "${minutes / 60}小时") }
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    if (adding) {
        AlertDialog(
            onDismissRequest = { adding = false },
            title = { Text("添加 HTTPS 订阅") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(value = draftName, onValueChange = { draftName = it }, label = { Text("名称（可选）") }, singleLine = true)
                    OutlinedTextField(value = draftUrl, onValueChange = { draftUrl = it; error = null }, label = { Text("HTTPS 订阅地址") }, singleLine = true)
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Text("启用自动更新")
                        Switch(checked = draftAutoUpdate, onCheckedChange = { draftAutoUpdate = it })
                    }
                    Text("更新间隔")
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        listOf(15, 30, 60, 360).forEach { minutes ->
                            FilterChip(
                                selected = draftInterval == minutes,
                                onClick = { draftInterval = minutes },
                                label = { Text(if (minutes < 60) "${minutes}分" else "${minutes / 60}小时") }
                            )
                        }
                    }
                    error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                }
            },
            confirmButton = {
                TextButton(enabled = draftUrl.isNotBlank(), onClick = {
                    val uri = runCatching { SubscriptionUrlPolicy.parse(draftUrl) }.getOrNull()
                    if (uri == null) {
                        error = "请输入有效的 HTTPS 订阅地址，不能包含内嵌账号或 URL 片段"
                    } else {
                        val profile = SubscriptionProfile(
                            id = UUID.randomUUID().toString(),
                            name = draftName.trim().ifBlank { uri.host },
                            url = uri.toString(),
                            autoUpdate = draftAutoUpdate,
                            intervalMinutes = draftInterval
                        )
                        saveProfiles(profiles + profile)
                        adding = false
                        refresh(profile)
                    }
                }) { Text("保存并更新") }
            },
            dismissButton = { TextButton(onClick = { adding = false }) { Text("取消") } }
        )
    }
}
