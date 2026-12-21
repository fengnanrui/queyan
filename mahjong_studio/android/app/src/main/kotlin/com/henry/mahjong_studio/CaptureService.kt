package com.henry.mahjong_studio

import android.app.*
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.*
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.*
import android.os.*
import android.view.*
import android.widget.TextView
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class CaptureService: Service() {
    companion object {var instance:CaptureService?=null;var ready:((String?)->Unit)?=null}
    private var projection:MediaProjection?=null
    private var display:VirtualDisplay?=null
    private var reader:ImageReader?=null
    private var panel:TextView?=null
    private val handler=Handler(Looper.getMainLooper())
    private var width=0;private var height=0
    override fun onBind(intent:Intent?)=null
    override fun onStartCommand(intent:Intent?,flags:Int,startId:Int):Int {
        if(intent?.action=="STOP") {stopSelf();return START_NOT_STICKY}
        if(projection!=null) {ready?.invoke(null);ready=null;return START_NOT_STICKY}
        try {
            val manager=getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            if(Build.VERSION.SDK_INT>=26) manager.createNotificationChannel(NotificationChannel("capture","屏幕读取",NotificationManager.IMPORTANCE_LOW))
            val stop=PendingIntent.getService(this,0,Intent(this,CaptureService::class.java).setAction("STOP"),PendingIntent.FLAG_IMMUTABLE)
            val builder=if(Build.VERSION.SDK_INT>=26) Notification.Builder(this,"capture") else Notification.Builder(this)
            val notification=builder.setSmallIcon(android.R.drawable.ic_menu_view).setContentTitle("雀研正在读取共享画面").setContentText("仅在本机分析 · 点击停止结束读取").addAction(android.R.drawable.ic_media_pause,"停止读取",stop).setOngoing(true).build()
            if(Build.VERSION.SDK_INT>=29) startForeground(71,notification,ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION) else startForeground(71,notification)
            val data=if(Build.VERSION.SDK_INT>=33) intent?.getParcelableExtra("data",Intent::class.java) else intent?.getParcelableExtra<Intent>("data")
            require(data!=null)
            projection=(getSystemService(MEDIA_PROJECTION_SERVICE) as MediaProjectionManager).getMediaProjection(intent!!.getIntExtra("code",0),data)
            projection!!.registerCallback(object:MediaProjection.Callback(){override fun onStop(){stopSelf()}
                override fun onCapturedContentResize(w:Int,h:Int){if(w>0&&h>0&& (width!=w||height!=h)) resize(w,h)}
            },handler)
            val metrics=resources.displayMetrics;width=metrics.widthPixels;height=metrics.heightPixels
            reader=ImageReader.newInstance(width,height,PixelFormat.RGBA_8888,2)
            display=projection!!.createVirtualDisplay("Queyan",width,height,metrics.densityDpi,DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,reader!!.surface,null,handler)
            instance=this;ready?.invoke(null);ready=null
        } catch(e:Exception) {ready?.invoke(e.message?:"屏幕读取启动失败");ready=null;stopSelf()}
        return START_NOT_STICKY
    }
    private fun resize(w:Int,h:Int) {width=w;height=h;display?.surface=null;reader?.close();reader=ImageReader.newInstance(w,h,PixelFormat.RGBA_8888,2);display?.resize(w,h,resources.displayMetrics.densityDpi);display?.surface=reader!!.surface}
    private val encoder = Executors.newSingleThreadExecutor()
    private var encoding = false

    fun frame(result: MethodChannel.Result, handStrip: Boolean) {
        if (encoding) {
            result.error("NO_FRAME", "上一帧仍在处理", null)
            return
        }
        // Only touch ImageReader on the main thread. Copy the pixels before
        // resize/stop can close the image, and encode the owned bitmap off it.
        val current = reader
        val bitmap = try {
            val image = current?.acquireLatestImage()
            if (image == null) {
                result.error("NO_FRAME", "等待新画面", null)
                return
            }
            image.use {
                val plane = it.planes[0]
                val padded = Bitmap.createBitmap(plane.rowStride / plane.pixelStride,
                    it.height, Bitmap.Config.ARGB_8888)
                padded.copyPixelsFromBuffer(plane.buffer)
                val top = if (handStrip) (it.height * 0.72).toInt() else 0
                Bitmap.createBitmap(padded, 0, top, it.width, it.height - top).also { cropped ->
                    if (cropped !== padded) padded.recycle()
                }
            }
        } catch (e: Exception) {
            result.error("FRAME", e.message, null)
            return
        }
        encoding = true
        encoder.execute {
            val encoded = runCatching {
                val out = ByteArrayOutputStream()
                check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, out))
                out.toByteArray()
            }
            bitmap.recycle()
            handler.post {
                encoding = false
                if (reader !== current) {
                    result.error("NO_FRAME", "画面已切换", null)
                } else {
                    encoded.fold({ result.success(it) }, { result.error("FRAME", it.message, null) })
                }
            }
        }
    }
    fun overlay(text:String) {
        if(panel==null){val wm=getSystemService(WINDOW_SERVICE) as WindowManager;val tv=TextView(this);tv.setTextColor(Color.rgb(245,225,180));tv.background=android.graphics.drawable.GradientDrawable().apply {setColor(Color.argb(242,18,46,44));cornerRadius=18f*resources.displayMetrics.density;setStroke((resources.displayMetrics.density).toInt(),Color.argb(90,219,195,137))};tv.elevation=8f*resources.displayMetrics.density;tv.setPadding(24,20,24,20);tv.textSize=15f
            val params=WindowManager.LayoutParams((280*resources.displayMetrics.density).toInt(),WindowManager.LayoutParams.WRAP_CONTENT,if(Build.VERSION.SDK_INT>=26)WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY else WindowManager.LayoutParams.TYPE_PHONE,WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,PixelFormat.TRANSLUCENT);params.gravity=Gravity.TOP or Gravity.START;params.x=16;params.y=150
            var x=0f;var y=0f;tv.setOnTouchListener {_,event->when(event.action){MotionEvent.ACTION_DOWN->{x=event.rawX;y=event.rawY};MotionEvent.ACTION_MOVE->{params.x+=(event.rawX-x).toInt();params.y+=(event.rawY-y).toInt();x=event.rawX;y=event.rawY;wm.updateViewLayout(tv,params)}};true};wm.addView(tv,params);panel=tv}
        panel?.text=text
    }
    fun hideOverlay(){val previous=panel;panel=null;previous?.let{try{(getSystemService(WINDOW_SERVICE) as WindowManager).removeView(it)}catch(_:IllegalArgumentException){}}}
    override fun onDestroy(){encoder.shutdown();instance=null;hideOverlay();display?.release();display=null;reader?.close();reader=null;val old=projection;projection=null;old?.stop();super.onDestroy()}
}
