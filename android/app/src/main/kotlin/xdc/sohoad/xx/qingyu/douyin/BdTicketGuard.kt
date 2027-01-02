package xdc.sohoad.xx.qingyu.douyin

import android.content.SharedPreferences
import android.util.Base64
import android.util.Log
import org.json.JSONObject
import java.net.URLDecoder
import java.security.KeyFactory
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.PKCS8EncodedKeySpec

/**
 * 抖音网页互动安全头（bd-ticket-guard-*）签名：
 * - ticket / ts_sign / pubKey 每次从 Cookie（WebView 同步下来的最新值）里取；
 * - 私钥（localStorage 的 s_sdk_crypt_sdk.ec_privateKey）存 SharedPreferences `interaction_private_key`；
 * - 签名：payload = ticket=<t>&path=<path>&timestamp=<秒>，SHA256withECDSA → Base64；
 * - client-data = Base64(JSON{ts_sign, req_content, req_sign, timestamp, t_trust:1})。
 * 缺任一项就不加头（返回空 map），请求行为与之前一致。
 */
class BdTicketGuard(private val prefs: SharedPreferences) {

    private fun log(msg: String) = Log.i(TAG, msg)
    private var loggedOnce = false

    fun privateKey(): String = prefs.getString("interaction_private_key", "").orEmpty()

    fun saveCredentials(
        ticket: String,
        tsSign: String,
        clientCert: String,
        privateKey: String,
        serverCert: String,
    ) {
        val e = prefs.edit()
        if (ticket.isNotEmpty()) e.putString("interaction_ticket", ticket)
        if (tsSign.isNotEmpty()) e.putString("interaction_ts_sign", tsSign)
        if (clientCert.isNotEmpty()) e.putString("interaction_client_cert", clientCert)
        if (privateKey.isNotEmpty()) e.putString("interaction_private_key", privateKey)
        if (serverCert.isNotEmpty()) e.putString("interaction_server_cert", serverCert)
        e.apply()
    }

    private fun jsonValue(raw: String?): String {
        if (raw.isNullOrBlank()) return ""
        val dec = try {
            URLDecoder.decode(raw, "UTF-8")
        } catch (_: Throwable) {
            raw
        }
        val t = dec.trim()
        if (t.startsWith("{")) {
            try {
                return JSONObject(t).optString("value", "")
            } catch (_: Throwable) {
            }
        }
        return t
    }

    /** 生成 5 个 bd-ticket-guard-* 请求头；凭据不全时返回空。 */
    fun guardHeaders(path: String, cookie: Map<String, String>): Map<String, String> {
        val out = LinkedHashMap<String, String>()
        val pk = privateKey()
        if (pk.isEmpty()) return out
        val ticket = jsonValue(cookie["bd_ticket_guard_ticket"])
        val tsSign = jsonValue(cookie["bd_ticket_guard_tssign"])
        val pubKey = jsonValue(cookie["bd_ticket_guard_pubKey"])
        if (ticket.isEmpty() || tsSign.isEmpty() || pubKey.isEmpty()) return out
        val ts = System.currentTimeMillis() / 1000
        val payload = "ticket=$ticket&path=$path&timestamp=$ts"
        val sig = signPayload(payload, pk) ?: return out
        val json = "{\"ts_sign\":\"" + esc(tsSign) +
            "\",\"req_content\":\"ticket,path,timestamp\",\"req_sign\":\"" +
            esc(sig) + "\",\"timestamp\":" + ts + ",\"t_trust\":1}"
        val clientData = Base64.encodeToString(json.toByteArray(Charsets.UTF_8), Base64.NO_WRAP)
        out["bd-ticket-guard-client-data"] = clientData
        out["bd-ticket-guard-ree-public-key"] = pubKey
        out["bd-ticket-guard-version"] = "2"
        out["bd-ticket-guard-web-sign-type"] = "1"
        out["bd-ticket-guard-web-version"] = "2"
        if (!loggedOnce) {
            loggedOnce = true
            log("guard headers ready path=$path sigLen=${sig.length} ticketLen=${ticket.length}")
        }
        return out
    }

    private fun esc(s: String): String {
        val sb = StringBuilder(s.length)
        for (c in s) {
            when (c) {
                '\\' -> sb.append("\\\\")
                '"' -> sb.append("\\\"")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                else -> sb.append(c)
            }
        }
        return sb.toString()
    }

    private fun signPayload(payload: String, pem: String): String? {
        return try {
            val key = privateKeyFrom(pem) ?: return null
            val sig = Signature.getInstance("SHA256withECDSA")
            sig.initSign(key)
            sig.update(payload.toByteArray(Charsets.UTF_8))
            Base64.encodeToString(sig.sign(), Base64.NO_WRAP)
        } catch (t: Throwable) {
            Log.w(TAG, "guard sign failed: ${t.message}")
            null
        }
    }

    private fun privateKeyFrom(raw: String): PrivateKey? {
        var s = raw.trim()
        if (s.startsWith("-----BEGIN")) {
            s = s.replace(Regex("-----[^-]+-----"), "").replace(Regex("\\s+"), "")
        } else {
            s = s.replace(Regex("\\s+"), "")
        }
        val der = try {
            Base64.decode(s, Base64.DEFAULT)
        } catch (_: Throwable) {
            return null
        }
        try {
            return KeyFactory.getInstance("EC").generatePrivate(PKCS8EncodedKeySpec(der))
        } catch (_: Throwable) {
        }
        // SEC1（BEGIN EC PRIVATE KEY）包成 PKCS8：PrivateKeyInfo{version 0, ecPublicKey/P-256, OCTET STRING(sec1)}
        return try {
            val version = byteArrayOf(0x02, 0x01, 0x00)
            val algId = byteArrayOf(
                0x30, 0x13, 0x06, 0x07, 0x2a, 0x86.toByte(), 0x48, 0xce.toByte(), 0x3d,
                0x02, 0x01, 0x06, 0x08, 0x2a, 0x86.toByte(), 0x48, 0xce.toByte(), 0x3d,
                0x03, 0x01, 0x07,
            )
            val octet = derLen(0x04, der.size) + der
            val inner = version + algId + octet
            val pkcs8 = derLen(0x30, inner.size) + inner
            KeyFactory.getInstance("EC").generatePrivate(PKCS8EncodedKeySpec(pkcs8))
        } catch (t: Throwable) {
            Log.w(TAG, "guard private key parse failed: ${t.message}")
            null
        }
    }

    private fun derLen(tag: Int, len: Int): ByteArray {
        if (len < 0x80) return byteArrayOf(tag.toByte(), len.toByte())
        val bytes = ArrayList<Byte>()
        when {
            len <= 0xFF -> bytes.add(len.toByte())
            len <= 0xFFFF -> {
                bytes.add((len shr 8).toByte())
                bytes.add(len.toByte())
            }
            else -> {
                bytes.add((len shr 16).toByte())
                bytes.add((len shr 8).toByte())
                bytes.add(len.toByte())
            }
        }
        val out = ByteArray(2 + bytes.size)
        out[0] = tag.toByte()
        out[1] = (0x80 or bytes.size).toByte()
        for (i in bytes.indices) out[2 + i] = bytes[i]
        return out
    }

    companion object {
        private const val TAG = "qingyuDouyin"
    }
}