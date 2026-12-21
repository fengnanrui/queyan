package com.henry.mahjong_studio

import android.app.Activity
import android.content.Intent
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.provider.Settings
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private var pendingExport: MethodChannel.Result? = null
    private var exportContent: String? = null
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger,"queyan/capture").setMethodCallHandler { call, result ->
            when(call.method) {
                "saveDocument" -> {
                    val name=call.argument<String>("name")
                    val content=call.argument<String>("content")
                    if(pendingExport!=null) result.error("BUSY","已有导出等待选择位置",null)
                    else if(name.isNullOrBlank() || content==null) result.error("INVALID_ARGUMENT","缺少文件名称或内容",null)
                    else {
                        pendingExport=result;exportContent=content
                        try {startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type="application/octet-stream"
                            putExtra(Intent.EXTRA_TITLE,name)
                        },4002)} catch(e:Exception) {pendingExport=null;exportContent=null;result.error("EXPORT_FAILED",e.message,null)}
                    }
                }
                "listWindows" -> result.success(listOf(mapOf("id" to 0,"title" to "选择共享的应用或屏幕","app" to "Android", "width" to 0, "height" to 0)))
                "permissionStatus" -> result.success(CaptureService.instance != null)
                "requestPermission", "startCapture" -> {
                    if (CaptureService.instance != null) { result.success(true); return@setMethodCallHandler }
                    if(pending!=null) result.error("BUSY","屏幕共享授权进行中",null)
                    else {
                        pending=result
                        if(Build.VERSION.SDK_INT>=33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS)!=android.content.pm.PackageManager.PERMISSION_GRANTED) {
                            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS),4003)
                        } else requestScreenCapture()

                    }
                }
                "stopCapture" -> { stopService(Intent(this,CaptureService::class.java));result.success(null) }
                "captureFrame" -> { val service=CaptureService.instance; if(service==null) result.error("STOPPED","屏幕共享已停止",null) else service.frame(result, call.argument<Boolean>("handStrip") == true) }
                "showOverlay", "updateOverlay" -> {
                    if(!Settings.canDrawOverlays(this)) result.error("OVERLAY_PERMISSION","请允许显示在其他应用上层",null)
                    else {
                        val service=CaptureService.instance
                        if(service==null) result.error("NOT_STARTED","请先开始屏幕读取",null)
                        else try {service.overlay(listOfNotNull(call.argument<String>("title"),call.argument<String>("text")).joinToString("\n\n").ifEmpty { "等待识别" });result.success(null)} catch(e:Exception) {result.error("OVERLAY_FAILED",e.message,null)}
                    }
                }
                "hideOverlay" -> { CaptureService.instance?.hideOverlay();result.success(null) }
                "overlayPermissionStatus" -> result.success(Settings.canDrawOverlays(this))
                "openPermissionSettings" -> { startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))); result.success(null) }
                "requestOverlayPermission" -> {startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")));result.success(null)}
                else -> result.notImplemented()
            }
        }
    }
    private fun requestScreenCapture() {
        try {
            val manager=getSystemService(MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            startActivityForResult(manager.createScreenCaptureIntent(),4001)
        } catch(e:Exception) {val answer=pending;pending=null;answer?.error("CAPTURE_FAILED",e.message,null)}
    }
    override fun onRequestPermissionsResult(requestCode:Int,permissions:Array<out String>,grantResults:IntArray) {
        super.onRequestPermissionsResult(requestCode,permissions,grantResults)
        if(requestCode==4003 && pending!=null) requestScreenCapture()
    }
    @Deprecated("Activity result API")
    override fun onActivityResult(requestCode:Int,resultCode:Int,data:Intent?) {
        super.onActivityResult(requestCode,resultCode,data)
        if(requestCode==4002) {
            val answer=pendingExport
            val content=exportContent
            pendingExport=null;exportContent=null
            val uri=data?.data
            if(resultCode!=Activity.RESULT_OK || uri==null) {answer?.success(false);return}
            if(content==null) {answer?.error("EXPORT_FAILED","导出内容已失效，请重新导出",null);return}
            // Write off the UI thread; resolve exactly once on the main thread.
            Thread {
                try {
                    val stream=contentResolver.openOutputStream(uri,"wt") ?: throw java.io.IOException("无法打开目标文件")
                    stream.use {it.write(content.toByteArray(Charsets.UTF_8));it.flush()}
                    runOnUiThread {answer?.success(true)}
                } catch(e:Exception) {runOnUiThread {answer?.error("EXPORT_FAILED",e.message,null)}}
            }.start()
            return
        }
        if(requestCode==4001) {
            val answer=pending;pending=null
            if(resultCode!=Activity.RESULT_OK || data==null) {answer?.error("DENIED","未授权屏幕共享",null);return}
            CaptureService.ready={error->runOnUiThread {if(error==null) answer?.success(true) else answer?.error("CAPTURE",error,null)}}
            val intent=Intent(this,CaptureService::class.java).putExtra("code",resultCode).putExtra("data",data)
            try {if(Build.VERSION.SDK_INT>=26) startForegroundService(intent) else startService(intent)} catch(e:Exception) {CaptureService.ready=null;answer?.error("CAPTURE_FAILED",e.message,null)}
        }
    }
}
