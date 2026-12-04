package com.omnilink.ui

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import coil.compose.AsyncImage
import com.omnilink.data.WallpaperMedia
import com.omnilink.data.WallpaperRotationMode
import com.omnilink.data.WallpaperSettings
import com.omnilink.data.WallpaperRotation
import kotlinx.coroutines.delay
import kotlin.random.Random

@Composable
fun WallpaperScreen(
    settings: WallpaperSettings,
    onSettingsChange: (WallpaperSettings) -> Unit
) {
    val context = LocalContext.current
    var pickerMessage by remember { mutableStateOf<String?>(null) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        var permissionFailures = 0
        val additions = uris.mapNotNull { uri ->
            val mime = context.contentResolver.getType(uri).orEmpty()
            val isVideo = mime.startsWith("video/")
            if (!isVideo && !mime.startsWith("image/")) return@mapNotNull null
            val persisted = runCatching {
                context.contentResolver.takePersistableUriPermission(
                    uri,
                    android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
            }.isSuccess
            if (!persisted) {
                permissionFailures += 1
                return@mapNotNull null
            }
            WallpaperMedia(uri.toString(), isVideo)
        }
        val combined = (settings.items + additions).distinctBy { it.uri }
        onSettingsChange(settings.copy(
            items = combined,
            selectedIndex = if (combined.isEmpty()) 0 else combined.lastIndex
        ))
        pickerMessage = when {
            permissionFailures > 0 -> "有 $permissionFailures 项无法保存长期访问权限，已跳过；请从系统文件选择器重新授权"
            additions.isEmpty() && uris.isNotEmpty() -> "没有可长期访问的照片或视频"
            additions.isNotEmpty() -> "已添加 ${additions.size} 项媒体"
            else -> null
        }
    }
    val selectedIndex = settings.selectedIndex.coerceIn(0, (settings.items.size - 1).coerceAtLeast(0))
    val selectedItem = settings.items.getOrNull(selectedIndex)

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("壁纸库", style = MaterialTheme.typography.titleLarge)
        Text("可同时选择照片和视频。系统文件选择器授权后，OmniLink 会保存访问权限，重启后仍可使用。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Button(onClick = { picker.launch(arrayOf("image/*", "video/*")) }) {
            Icon(Icons.Default.Image, contentDescription = null)
            Spacer(Modifier.width(8.dp))
            Text("选择照片 / 视频")
        }
        pickerMessage?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }

        if (selectedItem == null) {
            Card(Modifier.fillMaxWidth()) {
                Box(Modifier.fillMaxWidth().height(180.dp), contentAlignment = Alignment.Center) {
                    Text("还没有添加壁纸")
                }
            }
        } else {
            Card(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(if (selectedItem.isVideo) "视频预览" else "照片预览", style = MaterialTheme.typography.titleMedium)
                    if (selectedItem.isVideo) {
                        VideoWallpaper(Uri.parse(selectedItem.uri), settings.muted, Modifier.fillMaxWidth().height(220.dp))
                    } else {
                        AsyncImage(
                            model = Uri.parse(selectedItem.uri),
                            contentDescription = "壁纸预览",
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxWidth().height(220.dp).clip(RoundedCornerShape(12.dp))
                        )
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("第 ${selectedIndex + 1} / ${settings.items.size} 项", style = MaterialTheme.typography.bodySmall)
                        TextButton(onClick = {
                            val removed = settings.items[selectedIndex]
                            runCatching {
                                context.contentResolver.releasePersistableUriPermission(
                                    Uri.parse(removed.uri),
                                    android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION
                                )
                            }
                            val remaining = settings.items.filterIndexed { index, _ -> index != selectedIndex }
                            onSettingsChange(settings.copy(
                                items = remaining,
                                selectedIndex = selectedIndex.coerceAtMost((remaining.size - 1).coerceAtLeast(0))
                            ))
                        }) {
                            Icon(Icons.Default.Delete, contentDescription = null)
                            Text("移除")
                        }
                    }
                }
            }

            Text("已添加的媒体", style = MaterialTheme.typography.titleMedium)
            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                itemsIndexed(settings.items) { index, item ->
                    Card(
                        modifier = Modifier.size(88.dp).clickable {
                            onSettingsChange(settings.copy(selectedIndex = index))
                        },
                        colors = CardDefaults.cardColors(
                            containerColor = if (index == selectedIndex) MaterialTheme.colorScheme.primaryContainer
                            else MaterialTheme.colorScheme.surfaceVariant
                        )
                    ) {
                        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            if (item.isVideo) {
                                Icon(Icons.Default.PlayCircle, contentDescription = "视频", modifier = Modifier.size(34.dp))
                            } else {
                                AsyncImage(
                                    model = Uri.parse(item.uri),
                                    contentDescription = null,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize()
                                )
                            }
                            if (index == selectedIndex) {
                                Icon(Icons.Default.CheckCircle, contentDescription = "当前选择",
                                    tint = MaterialTheme.colorScheme.primary, modifier = Modifier.align(Alignment.TopEnd).padding(4.dp))
                            }
                        }
                    }
                }
            }

            HorizontalDivider()
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("自动轮换")
                    Text("在应用主要页面显示；进入壁纸管理页或应用后台时暂停轮换", style = MaterialTheme.typography.bodySmall)
                }
                Switch(
                    checked = settings.rotationEnabled,
                    onCheckedChange = { onSettingsChange(settings.copy(rotationEnabled = it && settings.items.size > 1)) }
                )
            }
            if (settings.rotationEnabled && settings.items.size > 1) {
                Text("切换间隔：${settings.rotationIntervalSeconds} 秒")
                Slider(
                    value = settings.rotationIntervalSeconds.toFloat(),
                    onValueChange = { onSettingsChange(settings.copy(rotationIntervalSeconds = it.toInt().coerceIn(10, 600))) },
                    valueRange = 10f..600f,
                    steps = 58
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(
                        selected = settings.rotationMode == WallpaperRotationMode.SEQUENTIAL,
                        onClick = { onSettingsChange(settings.copy(rotationMode = WallpaperRotationMode.SEQUENTIAL)) },
                        label = { Text("顺序轮换") }
                    )
                    FilterChip(
                        selected = settings.rotationMode == WallpaperRotationMode.RANDOM,
                        onClick = { onSettingsChange(settings.copy(rotationMode = WallpaperRotationMode.RANDOM)) },
                        label = { Text("随机轮换") }
                    )
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("视频静音")
                    Text("默认静音，降低打扰和耗电", style = MaterialTheme.typography.bodySmall)
                }
                Switch(checked = settings.muted, onCheckedChange = { onSettingsChange(settings.copy(muted = it)) })
            }
        }
    }
}

@Composable
fun WallpaperBackground(
    settings: WallpaperSettings,
    modifier: Modifier = Modifier,
    onSelectedIndexChange: (Int) -> Unit = {}
) {
    if (settings.items.isEmpty()) return
    var index by remember(settings.items, settings.selectedIndex) {
        mutableIntStateOf(settings.selectedIndex.coerceIn(0, settings.items.lastIndex))
    }
    val lifecycleOwner = LocalLifecycleOwner.current
    var appResumed by remember(lifecycleOwner) {
        mutableStateOf(lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED))
    }
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            appResumed = when (event) {
                Lifecycle.Event.ON_RESUME -> true
                Lifecycle.Event.ON_PAUSE, Lifecycle.Event.ON_STOP, Lifecycle.Event.ON_DESTROY -> false
                else -> appResumed
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    LaunchedEffect(settings.items, settings.rotationEnabled, settings.rotationIntervalSeconds, settings.rotationMode, appResumed) {
        if (!appResumed || !settings.rotationEnabled || settings.items.size < 2) return@LaunchedEffect
        while (appResumed) {
            delay(settings.rotationIntervalSeconds.coerceIn(10, 600) * 1000L)
            val nextIndex = WallpaperRotation.nextIndex(
                currentIndex = index,
                itemCount = settings.items.size,
                mode = settings.rotationMode,
                randomOffset = Random.nextInt(1, settings.items.size)
            )
            index = nextIndex
            onSelectedIndexChange(nextIndex)
        }
    }
    val item = settings.items.getOrNull(index) ?: return
    Box(modifier) {
        if (item.isVideo) {
            VideoWallpaper(Uri.parse(item.uri), settings.muted, Modifier.fillMaxSize())
        } else {
            AsyncImage(
                model = Uri.parse(item.uri),
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize()
            )
        }
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.22f)))
    }
}

@Composable
private fun VideoWallpaper(uri: Uri, muted: Boolean, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val player = remember(uri) {
        ExoPlayer.Builder(context).build().apply {
            setMediaItem(MediaItem.fromUri(uri))
            repeatMode = Player.REPEAT_MODE_ONE
            volume = if (muted) 0f else 1f
            prepare()
            playWhenReady = true
        }
    }
    SideEffect { player.volume = if (muted) 0f else 1f }
    DisposableEffect(player, lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START, Lifecycle.Event.ON_RESUME -> player.play()
                Lifecycle.Event.ON_PAUSE, Lifecycle.Event.ON_STOP -> player.pause()
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            player.release()
        }
    }
    AndroidView(
        factory = { viewContext ->
            PlayerView(viewContext).apply {
                useController = false
                resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                this.player = player
            }
        },
        update = { it.player = player },
        modifier = modifier
    )
}
