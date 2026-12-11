package com.nvt.app

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.nio.charset.Charset
import java.util.concurrent.Executors
import java.util.zip.ZipFile

class MainActivity : FlutterActivity() {
    private val channelName = "nvt/native"
    private val pickRequestCode = 7001
    private val treeRequestCode = 7002

    private val pool = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())

    private var pendingPick: MethodChannel.Result? = null
    private var pendingTree: MethodChannel.Result? = null

    private var pdfRenderer: PdfRenderer? = null
    private var pdfDescriptor: ParcelFileDescriptor? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result -> handle(call, result) }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getDirs" -> {
                val map = HashMap<String, String>()
                map["files"] = filesDir.absolutePath
                map["cache"] = cacheDir.absolutePath
                result.success(map)
            }
            "pickFile" -> pickFile(result)
            "pickFolder" -> pickFolder(result)
            "scanFolder" -> {
                val tree = call.argument<String>("tree")
                if (tree == null) { result.error("args", "tree required", null); return }
                bg(result) { scanFolder(tree) }
            }
            "copyUri" -> {
                val uri = call.argument<String>("uri")
                if (uri == null) { result.error("args", "uri required", null); return }
                bg(result) { copyToCache(Uri.parse(uri)) }
            }
            "decodeBytes" -> {
                val bytes = call.argument<ByteArray>("bytes")
                val name = call.argument<String>("charset") ?: "GB18030"
                if (bytes == null) {
                    result.error("args", "bytes required", null); return
                }
                bg(result) { decodeBytes(bytes, name) }
            }
            "transcodeToUtf8" -> {
                val path = call.argument<String>("path")
                val name = call.argument<String>("charset") ?: "GB18030"
                if (path == null) { result.error("args", "path required", null); return }
                bg(result) { transcodeToUtf8(path, name) }
            }
            "zipList" -> {
                val path = call.argument<String>("path")
                if (path == null) { result.error("args", "path required", null); return }
                bg(result) { zipList(path) }
            }
            "zipRead" -> {
                val path = call.argument<String>("path")
                val entry = call.argument<String>("entry")
                if (path == null || entry == null) { result.error("args", "path/entry required", null); return }
                bg(result) { zipRead(path, entry) }
            }
            "pdfOpen" -> {
                val path = call.argument<String>("path")
                if (path == null) { result.error("args", "path required", null); return }
                bg(result) { pdfOpen(path) }
            }
            "pdfPage" -> {
                val index = call.argument<Int>("index") ?: 0
                val width = call.argument<Int>("width") ?: 900
                bg(result) { pdfPage(index, width) }
            }
            "pdfClose" -> {
                bg(result) { pdfClose(); true }
            }
            "saveDownload" -> {
                val name = call.argument<String>("name")
                val content = call.argument<String>("content")
                if (name == null || content == null) { result.error("args", "name/content required", null); return }
                bg(result) { saveDownload(name, content) }
            }
            "keepScreenOn" -> {
                val on = call.argument<Boolean>("on") ?: false
                if (on) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun bg(result: MethodChannel.Result, block: () -> Any?) {
        pool.execute {
            try {
                val value = block()
                main.post { result.success(value) }
            } catch (t: Throwable) {
                val message = t.message ?: t.toString()
                main.post { result.error("native", message, null) }
            }
        }
    }

    private fun pickFile(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("busy", "A file picker is already open", null)
            return
        }
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
        intent.addCategory(Intent.CATEGORY_OPENABLE)
        intent.type = "*/*"
        intent.putExtra(
            Intent.EXTRA_MIME_TYPES,
            arrayOf(
                "text/plain",
                "text/markdown",
                "application/pdf",
                "application/epub+zip",
                "application/json",
                "application/octet-stream"
            )
        )
        try {
            startActivityForResult(intent, pickRequestCode)
        } catch (t: Throwable) {
            pendingPick = null
            result.error("nopicker", "No file picker available on this device", null)
        }
    }

    private fun pickFolder(result: MethodChannel.Result) {
        if (pendingTree != null) {
            result.error("busy", "A folder picker is already open", null)
            return
        }
        pendingTree = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        intent.addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
        )
        try {
            startActivityForResult(intent, treeRequestCode)
        } catch (t: Throwable) {
            pendingTree = null
            result.error("nopicker", "No folder picker available on this device", null)
        }
    }

    private fun scanFolder(tree: String): List<HashMap<String, Any>> {
        val treeUri = Uri.parse(tree)
        val out = ArrayList<HashMap<String, Any>>()
        val queue = ArrayList<String>()
        queue.add(DocumentsContract.getTreeDocumentId(treeUri))
        var head = 0

        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE
        )

        var folders = 0
        while (head < queue.size && out.size < 2000 && folders < 400) {
            val parentId = queue[head]
            head++
            folders++
            val childrenUri =
                DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentId)
            try {
                contentResolver.query(childrenUri, projection, null, null, null)?.use { c ->
                    while (c.moveToNext()) {
                        val docId = c.getString(0) ?: continue
                        val name = c.getString(1) ?: continue
                        val mime = c.getString(2) ?: ""
                        val size = if (c.isNull(3)) 0L else c.getLong(3)

                        if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                            if (!name.startsWith(".")) queue.add(docId)
                            continue
                        }
                        val lower = name.lowercase()
                        val readable = lower.endsWith(".txt") || lower.endsWith(".epub") ||
                            lower.endsWith(".md") || lower.endsWith(".markdown") ||
                            lower.endsWith(".pdf") || lower.endsWith(".json")
                        if (!readable || size <= 0) continue

                        val item = HashMap<String, Any>()
                        item["uri"] = DocumentsContract
                            .buildDocumentUriUsingTree(treeUri, docId).toString()
                        item["name"] = name
                        item["size"] = size
                        out.add(item)
                    }
                }
            } catch (_: Throwable) {
            }
        }
        return out
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == treeRequestCode) {
            val pending = pendingTree
            pendingTree = null
            if (pending == null) return
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                main.post { pending.success(null) }
                return
            }
            try {
                contentResolver.takePersistableUriPermission(
                    uri, Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
            } catch (_: Throwable) {
            }
            main.post { pending.success(uri.toString()) }
            return
        }
        if (requestCode != pickRequestCode) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val pending = pendingPick
        pendingPick = null
        if (pending == null) return
        if (resultCode != Activity.RESULT_OK || data == null || data.data == null) {
            main.post { pending.success(null) }
            return
        }
        val uri = data.data!!
        pool.execute {
            try {
                val value = copyToCache(uri)
                main.post { pending.success(value) }
            } catch (t: Throwable) {
                val message = t.message ?: t.toString()
                main.post { pending.error("copy", message, null) }
            }
        }
    }

    private fun copyToCache(uri: Uri): HashMap<String, Any> {
        var name = "import.txt"
        try {
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0 && cursor.moveToFirst()) {
                    val value = cursor.getString(index)
                    if (!value.isNullOrEmpty()) name = value
                }
            }
        } catch (_: Throwable) {
        }
        val ext = name.substringAfterLast('.', "").lowercase().filter { it.isLetterOrDigit() }.take(10)
        val target = File(cacheDir, "import_" + System.nanoTime() + (if (ext.isEmpty()) "" else ".$ext"))
        contentResolver.openInputStream(uri).use { input ->
            if (input == null) throw IllegalStateException("Cannot open the selected file")
            FileOutputStream(target).use { output ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val read = input.read(buffer)
                    if (read <= 0) break
                    output.write(buffer, 0, read)
                }
                output.flush()
            }
        }
        val map = HashMap<String, Any>()
        map["path"] = target.absolutePath
        map["name"] = name
        map["size"] = target.length()
        return map
    }

    private fun transcodeToUtf8(path: String, charsetName: String): String {
        val charset = try {
            Charset.forName(charsetName)
        } catch (t: Throwable) {
            Charset.forName("GB18030")
        }
        val source = File(path)
        if (!source.exists()) throw IllegalStateException("File not found")
        val target = File(cacheDir, "utf8_" + System.nanoTime() + ".txt")
        try {
            InputStreamReader(FileInputStream(source), charset).use { reader ->
                OutputStreamWriter(FileOutputStream(target), Charsets.UTF_8).use { writer ->
                    val buffer = CharArray(64 * 1024)
                    while (true) {
                        val read = reader.read(buffer)
                        if (read < 0) break
                        writer.write(buffer, 0, read)
                    }
                    writer.flush()
                }
            }
        } catch (t: Throwable) {
            target.delete()
            throw t
        }
        return target.absolutePath
    }

    private fun decodeBytes(bytes: ByteArray, charsetName: String): String {
        val charset = try {
            Charset.forName(charsetName)
        } catch (t: Throwable) {
            Charset.forName("GB18030")
        }
        return String(bytes, charset)
    }

    private fun zipList(path: String): List<String> {
        val names = ArrayList<String>()
        ZipFile(File(path)).use { zip ->
            val entries = zip.entries()
            while (entries.hasMoreElements()) {
                val entry = entries.nextElement()
                if (!entry.isDirectory) names.add(entry.name)
            }
        }
        return names
    }

    private fun zipRead(path: String, entryName: String): ByteArray {
        ZipFile(File(path)).use { zip ->
            val entry = zip.getEntry(entryName) ?: throw IllegalStateException("Missing zip entry: $entryName")
            zip.getInputStream(entry).use { input ->
                val output = ByteArrayOutputStream()
                val buffer = ByteArray(32 * 1024)
                while (true) {
                    val read = input.read(buffer)
                    if (read <= 0) break
                    output.write(buffer, 0, read)
                }
                return output.toByteArray()
            }
        }
    }

    @Synchronized
    private fun pdfOpen(path: String): Int {
        pdfCloseLocked()
        val file = File(path)
        if (!file.exists()) throw IllegalStateException("PDF file not found")
        val descriptor = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        val renderer = PdfRenderer(descriptor)
        pdfDescriptor = descriptor
        pdfRenderer = renderer
        return renderer.pageCount
    }

    @Synchronized
    private fun pdfPage(index: Int, requestedWidth: Int): ByteArray {
        val renderer = pdfRenderer ?: throw IllegalStateException("PDF is not open")
        if (index < 0 || index >= renderer.pageCount) throw IllegalStateException("Page out of range")
        var width = requestedWidth
        if (width < 240) width = 240
        if (width > 2000) width = 2000
        val page = renderer.openPage(index)
        try {
            var height = (width.toDouble() * page.height.toDouble() / page.width.toDouble()).toInt()
            if (height < 1) height = 1
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            canvas.drawColor(Color.WHITE)
            page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
            val output = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.JPEG, 88, output)
            bitmap.recycle()
            return output.toByteArray()
        } finally {
            page.close()
        }
    }

    @Synchronized
    private fun pdfClose() {
        pdfCloseLocked()
    }

    private fun pdfCloseLocked() {
        try {
            pdfRenderer?.close()
        } catch (_: Throwable) {
        }
        try {
            pdfDescriptor?.close()
        } catch (_: Throwable) {
        }
        pdfRenderer = null
        pdfDescriptor = null
    }

    private fun saveDownload(name: String, content: String): String {
        val values = ContentValues()
        values.put(MediaStore.Downloads.DISPLAY_NAME, name)
        values.put(MediaStore.Downloads.MIME_TYPE, "text/plain")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            values.put(MediaStore.Downloads.RELATIVE_PATH, "Download/NVT")
            values.put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val resolver = contentResolver
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("Could not create the file in Downloads")
        resolver.openOutputStream(uri).use { output ->
            if (output == null) throw IllegalStateException("Could not write to Downloads")
            output.write(content.toByteArray(Charsets.UTF_8))
            output.flush()
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val done = ContentValues()
            done.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, done, null, null)
        }
        return "Download/NVT/$name"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
    }

    override fun onDestroy() {
        pdfClose()
        pool.shutdownNow()
        super.onDestroy()
    }
}
