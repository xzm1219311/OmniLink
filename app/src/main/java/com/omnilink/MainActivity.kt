package com.omnilink

import android.app.Activity
import android.content.Intent
import android.content.BroadcastReceiver
import android.content.IntentFilter
import android.os.Build
import android.net.VpnService
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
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
import com.omnilink.parser.SubscriptionUrlPolicy
import com.omnilink.parser.SubscriptionImportResult
import com.omnilink.core.singbox.SingBoxBuildResult
import com.omnilink.core.singbox.SingBoxConfigBuilder
import com.omnilink.core.singbox.SingBoxChainConfigBuilder
import com.omnilink.core.singbox.ProxyChainProfile
import com.omnilink.core.singbox.ChainHop
import com.omnilink.data.ChainSelectionStore
import com.omnilink.data.WallpaperStore
import com.omnilink.data.RoutingPolicyStore
import com.omnilink.data.SubscriptionStore
import com.omnilink.data.WallpaperSettings
import com.omnilink.core.singbox.RoutingPolicy
import com.omnilink.core.NetworkDiagnostics
import com.omnilink.ui.WallpaperScreen
import com.omnilink.ui.WallpaperBackground
import com.omnilink.ui.RoutingSettingsScreen
import com.omnilink.ui.SubscriptionManagerScreen
import com.omnilink.subscription.SubscriptionUpdateScheduler
import com.omnilink.core.CoreKind
import com.omnilink.core.CoreStartResult
import com.omnilink.vpn.OmniVpnService

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val store = NodeStore(applicationContext)
        val chainStore = ChainSelectionStore(applicationContext)
        val wallpaperStore = WallpaperStore(applicationContext)
        val routingStore = RoutingPolicyStore(applicationContext)
        val subscriptionStore = SubscriptionStore(applicationContext)
        SubscriptionUpdateScheduler.ensureScheduled(applicationContext)
        setContent { OmniLinkApp(store, chainStore, wallpaperStore, routingStore, subscriptionStore) }
    }
}

@Composable
private fun OmniLinkApp(store: NodeStore, chainStore: ChainSelectionStore, wallpaperStore: WallpaperStore, routingStore: RoutingPolicyStore, subscriptionStore: SubscriptionStore) {
    var selected by remember { mutableStateOf("首页") }
    val initialNodeLoad = remember { runCatching { store.load() } }
    var storageError by remember { mutableStateOf(initialNodeLoad.exceptionOrNull()?.message) }
    val nodes = remember { mutableStateListOf<Node>().apply { addAll(initialNodeLoad.getOrDefault(emptyList())) } }
    var showImport by remember { mutableStateOf(false) }
    var showManual by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    var importReport by remember { mutableStateOf<SubscriptionImportResult?>(null) }
    var showImportReport by remember { mutableStateOf(false) }
    var vpnPermissionStatus by remember { mutableStateOf("尚未请求系统 VPN 授权") }
    var vpnState by remember { mutableStateOf(OmniVpnService.lastState) }
    var vpnMessage by remember { mutableStateOf(OmniVpnService.lastMessage) }
    var exitIp by remember { mutableStateOf<String?>(null) }
    var exitIpError by remember { mutableStateOf<String?>(null) }
    var checkingExitIp by remember { mutableStateOf(false) }
    var selectedNodeId by remember { mutableStateOf<String?>(null) }
    var importing by remember { mutableStateOf(false) }
    val savedChain = remember { chainStore.load() }
    val hopSelections = remember {
        mutableStateListOf<androidx.compose.runtime.snapshots.SnapshotStateList<String>>().apply {
            savedChain.hops.take(5).forEach { candidates ->
                add(mutableStateListOf<String>().apply { addAll(candidates) })
            }
            while (size < 2) add(mutableStateListOf())
        }
    }
    var chainEnabled by remember { mutableStateOf(savedChain.enabled) }
    var chainTestUrl by remember { mutableStateOf(savedChain.testUrl) }
    var chainInterval by remember { mutableStateOf(savedChain.interval) }
    var chainTolerance by remember { mutableIntStateOf(savedChain.tolerance) }
    fun saveChainSelections() = chainStore.save(
        hopSelections.map { it.toList() }, chainEnabled, chainTestUrl, chainInterval, chainTolerance
    )
    var wallpaperSettings by remember { mutableStateOf(wallpaperStore.load()) }
    var routingPolicy by remember { mutableStateOf(routingStore.load()) }
    fun saveRoutingPolicy(next: RoutingPolicy) {
        routingPolicy = next
        routingStore.save(next)
    }
    fun saveWallpaperSettings(next: WallpaperSettings) {
        wallpaperSettings = next
        wallpaperStore.save(next)
    }
    fun replaceNodes(updated: List<Node>) {
        nodes.clear()
        nodes.addAll(updated)
        val validIds = updated.mapTo(mutableSetOf()) { it.id }
        val seenChainIds = mutableSetOf<String>()
        hopSelections.forEach { candidates ->
            candidates.retainAll(validIds)
            val duplicates = candidates.filterNot { seenChainIds.add(it) }
            candidates.removeAll(duplicates.toSet())
        }
        saveChainSelections()
        if (selectedNodeId?.let { it in validIds } != true) selectedNodeId = updated.firstOrNull()?.id
        storageError = null
    }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                runCatching { store.load() }
                    .onSuccess(::replaceNodes)
                    .onFailure { storageError = it.message ?: "节点存储不可用" }
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    val selectedNode = nodes.firstOrNull { it.id == selectedNodeId } ?: nodes.firstOrNull()
    fun chainCandidateSupported(node: Node): Boolean =
        SingBoxConfigBuilder.buildOutbound(node) is SingBoxConfigBuilder.OutboundResult.Ready
    fun startSelectedProxy() {
        if (storageError != null) { vpnMessage = "节点数据不可读取，已阻止连接和覆盖"; return }
        exitIp = null
        exitIpError = null
        val built = if (chainEnabled) {
            SingBoxChainConfigBuilder.build(
                nodes.toList(),
                ProxyChainProfile(
                    hops = hopSelections.mapIndexed { index, candidates ->
                        ChainHop("第 ${index + 1} 跳", candidates.toList())
                    },
                    testUrl = chainTestUrl,
                    interval = chainInterval,
                    tolerance = chainTolerance
                ),
                routingPolicy = routingPolicy
            )
        } else {
            val node = nodes.firstOrNull { it.id == selectedNodeId } ?: nodes.firstOrNull()
            if (node == null) {
                vpnMessage = "请先导入或添加一个节点"
                return
            }
            SingBoxConfigBuilder.build(node, routingPolicy)
        }
        when (built) {
            is SingBoxBuildResult.Unsupported -> vpnMessage = built.reason
            is SingBoxBuildResult.Success -> {
                scope.launch {
                    val registry = (context.applicationContext as OmniLinkApplication).coreAdapters
                    val adapter = registry.get(CoreKind.SING_BOX)
                    if (adapter == null) {
                        vpnMessage = "sing-box 核心尚未注册"
                        return@launch
                    }
                    when (val result = adapter.start(built.json)) {
                        CoreStartResult.Starting -> vpnMessage = if (chainEnabled) "自动测速链已提交，正在选择各跳最优节点" else "已提交启动请求，正在初始化 sing-box"
                        CoreStartResult.Started -> vpnMessage = if (chainEnabled) "自动测速链已启动" else "sing-box 已启动"
                        is CoreStartResult.Failed -> vpnMessage = result.reason
                    }
                }
            }
        }
    }
    val vpnPermissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode == Activity.RESULT_OK) startSelectedProxy()
        else vpnMessage = "系统 VPN 授权未完成"
    }
    DisposableEffect(context) {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(receiverContext: android.content.Context?, intent: Intent?) {
                if (intent?.action != OmniVpnService.ACTION_STATE) return
                vpnState = intent.getStringExtra(OmniVpnService.EXTRA_STATE) ?: OmniVpnService.STATE_ERROR
                vpnMessage = intent.getStringExtra(OmniVpnService.EXTRA_MESSAGE)
            }
        }
        val filter = IntentFilter(OmniVpnService.ACTION_STATE)
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(receiver, filter, android.content.Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            context.registerReceiver(receiver, filter)
        }
        onDispose { runCatching { context.unregisterReceiver(receiver) } }
    }

    MaterialTheme(colorScheme = darkColorScheme()) {
        Scaffold(containerColor = androidx.compose.ui.graphics.Color.Transparent, bottomBar = {
            NavigationBar {
                listOf("首页", "节点", "链路", "壁纸", "设置").forEach { item ->
                    NavigationBarItem(
                        selected = selected == item,
                        onClick = { selected = item },
                        icon = {
                            Icon(when (item) {
                                "节点" -> Icons.Default.Dns
                                "链路" -> Icons.Default.AccountTree
                                "壁纸" -> Icons.Default.Wallpaper
                                "设置" -> Icons.Default.Settings
                                else -> Icons.Default.Home
                            }, contentDescription = item)
                        },
                        label = { Text(item) }
                    )
                }
            }
        }) { padding ->
            Box(Modifier.fillMaxSize()) {
                if (selected != "壁纸" && wallpaperSettings.items.isNotEmpty()) {
                    WallpaperBackground(
                        settings = wallpaperSettings,
                        modifier = Modifier.fillMaxSize(),
                        onSelectedIndexChange = { nextIndex ->
                            if (wallpaperSettings.selectedIndex != nextIndex) {
                                saveWallpaperSettings(wallpaperSettings.copy(selectedIndex = nextIndex))
                            }
                        }
                    )
                    Box(Modifier.fillMaxSize().background(androidx.compose.ui.graphics.Color.Black.copy(alpha = 0.16f)))
                } else {
                    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background))
                }
                LazyColumn(
                    modifier = Modifier.fillMaxSize().padding(padding).padding(20.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                item {
                    Text("OmniLink", style = MaterialTheme.typography.headlineLarge)
                    Text("Android 代理客户端 · 核心功能开发阶段",
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                storageError?.let { error ->
                    item { Text("存储保护：$error", color = MaterialTheme.colorScheme.error) }
                }
                if (selected == "首页") {
                    item {
                        Card {
                            Column(Modifier.fillMaxWidth().padding(18.dp)) {
                                Text("连接状态", style = MaterialTheme.typography.titleMedium)
                                Spacer(Modifier.height(8.dp))
                                Text(
                                    when (vpnState) {
                                        OmniVpnService.STATE_STARTED -> "核心已启动"
                                        OmniVpnService.STATE_STARTING -> "正在连接"
                                        OmniVpnService.STATE_ERROR -> "连接失败"
                                        else -> "未连接"
                                    },
                                    style = MaterialTheme.typography.headlineMedium
                                )
                                Text(selectedNode?.let { "当前节点：${it.name} · ${it.protocol.name}" } ?: "请先添加节点",
                                    style = MaterialTheme.typography.bodySmall)
                                if (vpnState == OmniVpnService.STATE_STARTED) {
                                    Text("核心启动不代表网络一定可用；请检测出口 IP 确认实际连通性。",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                Text(vpnMessage ?: vpnPermissionStatus, style = MaterialTheme.typography.bodySmall)
                                exitIp?.let { Text("当前出口 IP：$it", style = MaterialTheme.typography.bodySmall) }
                                exitIpError?.let { Text("出口检测失败：$it", color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    OutlinedButton(
                                        onClick = {
                                            scope.launch {
                                                checkingExitIp = true
                                                exitIpError = null
                                                NetworkDiagnostics.fetchPublicIp()
                                                    .onSuccess { exitIp = it }
                                                    .onFailure { exitIpError = it.message ?: "网络检测失败" }
                                                checkingExitIp = false
                                            }
                                        },
                                        enabled = vpnState == OmniVpnService.STATE_STARTED && !checkingExitIp
                                    ) { Text(if (checkingExitIp) "检测中…" else "检测出口 IP") }
                                }
                                Spacer(Modifier.height(8.dp))
                                Button(onClick = {
                                    if (vpnState == OmniVpnService.STATE_STARTED || vpnState == OmniVpnService.STATE_STARTING) {
                                        exitIp = null
                                        exitIpError = null
                                        context.stopService(Intent(context, OmniVpnService::class.java))
                                    } else {
                                        val prepare = VpnService.prepare(context)
                                        if (prepare == null) startSelectedProxy()
                                        else vpnPermissionLauncher.launch(prepare)
                                    }
                                }, enabled = (storageError == null && (if (chainEnabled) hopSelections.size >= 2 && hopSelections.all { it.isNotEmpty() } else selectedNode != null)) || vpnState == OmniVpnService.STATE_STARTED) {
                                    Text(if (vpnState == OmniVpnService.STATE_STARTED || vpnState == OmniVpnService.STATE_STARTING) "断开代理" else "连接代理")
                                }
                            }
                        }
                    }
                    item { Text("节点数量：${nodes.size}", style = MaterialTheme.typography.titleLarge) }
                    item { Button(onClick = { selected = "节点" }) { Text("管理节点") } }
                } else if (selected == "节点") {
                    item {
                        Text("节点管理", style = MaterialTheme.typography.titleLarge)
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Button(onClick = { showImport = true }, enabled = storageError == null) {
                                Icon(Icons.Default.ContentPaste, contentDescription = null)
                                Spacer(Modifier.width(6.dp)); Text("导入链接")
                            }
                            OutlinedButton(onClick = { showManual = true }, enabled = storageError == null) {
                                Icon(Icons.Default.Add, contentDescription = null)
                                Spacer(Modifier.width(6.dp)); Text("手动添加")
                            }
                            OutlinedButton(onClick = { selected = "订阅" }, enabled = storageError == null) { Text("订阅管理") }
                        }
                    }
                    if (nodes.isEmpty()) {
                        item { Text("暂无节点。可以粘贴分享链接导入，或手动填写服务器信息。") }
                    } else {
                        // Include the position in the lazy key: older/imported subscriptions can
                        // contain duplicate endpoint IDs, which otherwise crash LazyColumn on entry.
                        itemsIndexed(nodes, key = { index, node -> "${node.id}#${index}" }) { _, node ->
                            Card(modifier = Modifier.clickable { selectedNodeId = node.id }) {
                                ListItem(
                                    headlineContent = { Text(node.name) },
                                    supportingContent = { Text((if (node.id == selectedNodeId || (selectedNodeId == null && nodes.firstOrNull()?.id == node.id)) "当前 · " else "") + "${node.protocol.name} · ${node.server}:${node.port} · ${node.status}") },
                                    leadingContent = { Icon(Icons.Default.Dns, contentDescription = null) },
                                    trailingContent = {
                                        IconButton(onClick = {
                                            val updated = nodes.filterNot { it.id == node.id }
                                            runCatching { store.save(updated) }
                                                .onSuccess { replaceNodes(updated) }
                                                .onFailure { storageError = it.message ?: "节点保存失败" }
                                        }, enabled = storageError == null) { Icon(Icons.Default.Delete, contentDescription = "删除节点") }
                                    }
                                )
                            }
                        }
                    }
                } else if (selected == "订阅") {
                    item {
                        SubscriptionManagerScreen(
                            subscriptionStore, store, ::replaceNodes,
                            wallpaperSettings, ::saveWallpaperSettings
                        )
                    }
                } else if (selected == "链路") {
                    item {
                        Text("链式代理 · 自动测速", style = MaterialTheme.typography.titleLarge)
                        Text("支持 2–5 跳。每一跳可配置多个候选，sing-box 会自动测速；后续跳的测速流量通过前一跳当前选中的节点。")
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text("连接时启用自动链")
                            Switch(checked = chainEnabled, onCheckedChange = {
                                chainEnabled = it
                                saveChainSelections()
                            })
                        }
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedButton(enabled = hopSelections.size < 5, onClick = {
                                hopSelections.add(mutableStateListOf())
                                saveChainSelections()
                            }) { Text("增加一跳") }
                            OutlinedButton(enabled = hopSelections.size > 2, onClick = {
                                hopSelections.removeAt(hopSelections.lastIndex)
                                saveChainSelections()
                            }) { Text("移除末跳") }
                        }
                        OutlinedTextField(
                            value = chainTestUrl,
                            onValueChange = {
                                chainTestUrl = it
                                saveChainSelections()
                            },
                            modifier = Modifier.fillMaxWidth(),
                            singleLine = true,
                            label = { Text("自动测速地址（HTTPS）") },
                            supportingText = { Text("建议使用能稳定访问的 204 检测地址；非 HTTPS 地址会在连接时拒绝") }
                        )
                        Text("测速间隔")
                        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            listOf("30s", "1m", "3m", "5m", "10m").forEach { interval ->
                                FilterChip(
                                    selected = chainInterval == interval,
                                    onClick = {
                                        chainInterval = interval
                                        saveChainSelections()
                                    },
                                    label = { Text(interval) }
                                )
                            }
                        }
                        Text("切换容差：${chainTolerance} ms")
                        Slider(
                            value = chainTolerance.toFloat(),
                            onValueChange = { chainTolerance = it.toInt().coerceIn(0, 1000) },
                            onValueChangeFinished = { saveChainSelections() },
                            valueRange = 0f..1000f,
                            steps = 19
                        )
                    }
                    hopSelections.forEachIndexed { hopIndex, candidates ->
                        item {
                            Text(
                                "第 ${hopIndex + 1} 跳：${if (hopIndex == hopSelections.lastIndex) "出口候选" else "中转候选"}",
                                style = MaterialTheme.typography.titleMedium
                            )
                            Text(
                                if (hopIndex == 0) "选择入口节点；可多选，系统自动选择可用节点"
                                else "本跳候选会通过第 ${hopIndex} 跳建立连接",
                                style = MaterialTheme.typography.bodySmall
                            )
                        }
                        item {
                            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                nodes.forEach { node ->
                                    val selectedHere = node.id in candidates
                                    val selectedElsewhere = hopSelections.withIndex().any { (index, other) ->
                                        index != hopIndex && node.id in other
                                    }
                                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                        Column(Modifier.weight(1f)) {
                                            Text(node.name)
                                            Text("${node.protocol.name} · ${node.server}:${node.port}" +
                                                if (chainCandidateSupported(node)) "" else " · 当前核心暂不支持",
                                                style = MaterialTheme.typography.bodySmall)
                                        }
                                        Checkbox(
                                            enabled = chainCandidateSupported(node) &&
                                                (selectedHere || (!selectedElsewhere && candidates.size < 20)),
                                            checked = selectedHere,
                                            onCheckedChange = { checked ->
                                                if (checked) {
                                                    if (candidates.size >= 20) {
                                                        vpnMessage = "每一跳最多选择 20 个候选节点"
                                                        return@Checkbox
                                                    }
                                                    if (!selectedElsewhere && node.id !in candidates) candidates.add(node.id)
                                                } else candidates.remove(node.id)
                                                saveChainSelections()
                                            }
                                        )
                                    }
                                }
                            }
                        }
                    }
                    item {
                        Text("当前候选：" + hopSelections.mapIndexed { index, candidates ->
                            "第 ${index + 1} 跳 ${candidates.size} 个"
                        }.joinToString("；"))
                        Text("当前测速：$chainTestUrl · 每 $chainInterval 复测 · 容差 $chainTolerance ms", style = MaterialTheme.typography.bodySmall)
                    }
                } else if (selected == "壁纸") {
                    item { WallpaperScreen(wallpaperSettings, ::saveWallpaperSettings) }
                } else if (selected == "设置") {
                    item { RoutingSettingsScreen(routingPolicy, ::saveRoutingPolicy) }
                } else {
                    item { Text(selected, style = MaterialTheme.typography.titleLarge) }
                }
                if (message != null) {
                    item { Text(message!!, color = MaterialTheme.colorScheme.error) }
                }
                if (importReport != null) {
                    item {
                        TextButton(onClick = { showImportReport = true }) {
                            Text("查看完整导入报告")
                        }
                    }
                }
                }
            }
        }
    }

    if (showImport) {
        ImportNodeDialog(
            onDismiss = { showImport = false },
            importing = importing,
            onImport = { raw, allowInsecureHttp ->
                scope.launch {
                    importing = true
                    val result = withContext(Dispatchers.IO) {
                        val value = raw.trim()
                        val content = if (SubscriptionUrlPolicy.isRemoteSubscriptionAddress(value)) {
                            SubscriptionFetcher.fetch(value, allowInsecureHttp)
                        } else {
                            Result.success(value)
                        }
                        content.map(SubscriptionParser::parse)
                    }
                    result.onSuccess { parsed ->
                        importReport = parsed
                        var added = 0
                        // A single subscription may repeat the same endpoint. Keep only the
                        // first occurrence and also exclude IDs already stored on this device.
                        val knownIds = nodes.mapTo(mutableSetOf()) { it.id }
                        val newNodes = parsed.nodes.filter { candidate -> knownIds.add(candidate.id) }
                        added = newNodes.size
                        if (newNodes.isNotEmpty()) {
                            val updated = nodes.toList() + newNodes
                            runCatching { store.save(updated) }
                                .onSuccess { replaceNodes(updated) }
                                .onFailure { storageError = it.message ?: "节点保存失败" }
                        }
                        message = if (storageError != null) "节点数据未写入：${storageError}" else
                            "识别格式：${parsed.format}；新增 ${added} 个，跳过 ${parsed.skippedCount} 个，失败 ${parsed.failedCount} 个" +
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

    if (showImportReport) {
        val report = importReport
        if (report != null) {
            AlertDialog(
                onDismissRequest = { showImportReport = false },
                title = { Text("导入结果详情") },
                text = {
                    Column(
                        Modifier.heightIn(max = 460.dp).verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Text("格式：${report.format} · 总条目：${report.totalEntries}")
                        Text("成功：${report.parsedCount} · 跳过：${report.skippedCount} · 失败：${report.failedCount}")
                        if (report.skipped.isNotEmpty()) {
                            HorizontalDivider()
                            Text("已明确跳过（${report.skippedCount}）", style = MaterialTheme.typography.titleSmall)
                            report.skipped.forEach { issue ->
                                Text("#${issue.index} · ${issue.name ?: "未命名"} · ${issue.protocol ?: "未知协议"}\n${issue.reason}", style = MaterialTheme.typography.bodySmall)
                            }
                        }
                        if (report.errors.isNotEmpty()) {
                            HorizontalDivider()
                            Text("解析失败（${report.failedCount}）", style = MaterialTheme.typography.titleSmall)
                            report.errors.forEach { issue ->
                                Text("#${issue.index} · ${issue.name ?: "未命名"} · ${issue.protocol ?: "未知协议"}\n${issue.reason}", style = MaterialTheme.typography.bodySmall)
                            }
                        }
                        if (report.skipped.isEmpty() && report.errors.isEmpty()) {
                            Text("所有条目均已成功解析。")
                        }
                    }
                },
                confirmButton = {
                    TextButton(onClick = { showImportReport = false }) { Text("关闭") }
                }
            )
        }
    }

    if (showManual) {
        ManualNodeDialog(
            onDismiss = { showManual = false },
            onSave = { node ->
                val updated = nodes.toList() + node
                runCatching { store.save(updated) }
                    .onSuccess {
                        replaceNodes(updated)
                        message = "已保存节点：${node.name}"
                        showManual = false
                    }
                    .onFailure {
                        storageError = it.message ?: "节点保存失败"
                        message = "节点未保存：${storageError}"
                    }
            }
        )
    }
}

@Composable
private fun ImportNodeDialog(importing: Boolean, onDismiss: () -> Unit, onImport: (String, Boolean) -> Unit) {
    var text by remember { mutableStateOf("") }
    var showHttpWarning by remember { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("导入节点链接") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("支持 HTTP/HTTPS 订阅网址（HTTP 会先显示安全确认）、Clash/Mihomo YAML、sing-box JSON、SIP008、Base64 URI 订阅和多行节点链接。")
                OutlinedTextField(value = text, onValueChange = { text = it },
                    label = { Text("粘贴分享链接") }, minLines = 4, maxLines = 8)
            }
        },
        confirmButton = {
            TextButton(
                onClick = {
                    if (SubscriptionUrlPolicy.isHttpRemoteSubscriptionAddress(text.trim())) {
                        showHttpWarning = true
                    } else {
                        onImport(text, false)
                    }
                },
                enabled = text.isNotBlank() && !importing
            ) { Text(if (importing) "获取中…" else "导入") }
        },
        dismissButton = { TextButton(onClick = onDismiss, enabled = !importing) { Text("取消") } }
    )
    if (showHttpWarning) {
        AlertDialog(
            onDismissRequest = { showHttpWarning = false },
            title = { Text("HTTP 订阅安全风险") },
            text = {
                Text("此订阅使用未加密的 HTTP。订阅地址中的 token、节点信息和服务器返回内容可能被网络运营方或中间人读取、记录或篡改。仅在你信任该公益订阅来源并接受风险时继续。继续仅授权本次导入。")
            },
            confirmButton = {
                TextButton(onClick = {
                    showHttpWarning = false
                    onImport(text, true)
                }) { Text("我了解风险，继续") }
            },
            dismissButton = {
                TextButton(onClick = { showHttpWarning = false }) { Text("取消") }
            }
        )
    }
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
