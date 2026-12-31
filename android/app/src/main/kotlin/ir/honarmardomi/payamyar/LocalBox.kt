package ir.honarmardomi.payamyar
import android.content.Context
import android.content.ContentUris
import android.content.ContentValues
import android.provider.Telephony
import org.json.JSONObject
import java.io.File
import java.util.UUID

object LocalBox {
    private fun root(c: Context) = File(c.noBackupFilesDir,"box4").apply { mkdirs() }
    private fun read(f: File): JSONObject {
        val raw = f.readText()
        require(raw.startsWith("v2:"))
        val row = JSONObject(SecureVault.decryptQueue(raw))
        require(row.getString("key")==f.name)
        return row
    }
    fun sweep(c: Context) {
        val cutoff = System.currentTimeMillis()-30L*86400000
        root(c).listFiles()?.filter { it.name.startsWith("bin_") && it.lastModified()<cutoff }?.forEach { f ->
            runCatching { if(read(f).getLong("saved")<cutoff) f.delete() }
        }
    }
    @Synchronized fun move(c: Context,id: Long,privateBox: Boolean): Boolean {
        require(id>0 && SmsCore.isDefault(c))
        val uri = ContentUris.withAppendedId(Telephony.Sms.CONTENT_URI,id)
        val key = (if(privateBox) "safe_" else "bin_")+UUID.randomUUID()
        val row = JSONObject().put("key",key).put("saved",System.currentTimeMillis())
        val cols = arrayOf("address","body","date","type","read","date_sent","sub_id")
        c.contentResolver.query(uri,cols,null,null,null)?.use { cursor ->
            if(!cursor.moveToFirst()) return false
            cols.forEachIndexed { i,k -> if(!cursor.isNull(i)) row.put(k,cursor.getString(i)) }
        } ?: return false
        if(row.optInt("type") !in 1..2) return false
        val file = File(root(c),key)
        val output = android.util.AtomicFile(file)
        val bytes = SecureVault.encryptIncoming(row.toString()).toByteArray()
        val stream = output.startWrite()
        try { stream.write(bytes);output.finishWrite(stream) } catch(e:Exception){output.failWrite(stream);throw e}
        check(read(file).getString("body")==row.getString("body"))
        if(c.contentResolver.delete(uri,null,null)==1)return true
        file.delete()
        return false
    }
    @Synchronized fun list(c:Context,privateBox:Boolean):List<Map<String,String>> {
        sweep(c)
        return root(c).listFiles().orEmpty().filter{it.name.startsWith(if(privateBox)"safe_" else "bin_")}
            .sortedByDescending{it.lastModified()}.take(200).mapNotNull{ f ->
                runCatching { val r=read(f);mapOf("key" to f.name,"body" to r.getString("body").take(1500),"address" to r.optString("address")) }.getOrNull()
            }
    }
    @Synchronized fun restore(c:Context,key:String):Boolean {
        require(SmsCore.isDefault(c) && key.matches(Regex("(safe|bin)_[a-f0-9-]{36}")))
        val f=File(root(c),key)
        val r=read(f)
        require(r.getInt("type") in 1..2)
        val v=ContentValues()
        for(k in listOf("address","body","date","type","read","date_sent","sub_id")) if(r.has(k))v.put(k,r.getString(k))
        if(c.contentResolver.insert(Telephony.Sms.CONTENT_URI,v)==null)return false
        return f.delete()
    }
    @Synchronized fun reply(c:Context,number:String,sim:Int) {
        val phone=number.replace(Regex("^\\+98"),"0")
        if(!phone.matches(Regex("09[0-9]{9}")))return
        val a=JSONObject(SecureVault.get(c,"away4")?:return)
        if(a.optString("phone")!=phone || a.optLong("until")<System.currentTimeMillis())return
        SecureVault.remove(c,"away4")
        SmsCore.queue(c,phone,if(a.optBoolean("drive"))"در حال رانندگی هستم. بعداً پاسخ می‌دهم." else "در جلسه هستم. بعداً پاسخ می‌دهم.",sim,10000)
    }
}