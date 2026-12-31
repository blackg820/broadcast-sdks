package uk.blackt.broadcast

fun main() {
    var threw = false
    try { BroadcastClient("bc_live_test_key", "http://remote.example") } catch (_: IllegalArgumentException) { threw = true }
    check(threw) { "Expected HTTPS enforcement error" }
    val c = BroadcastClient("bc_live_secret_xyz", "https://broadcast.blackt.uk")
    check(!c.toString().contains("bc_live_secret_xyz")) { "API key must be redacted" }
    check(BroadcastClient.verifyWebhookSecret("whsec_abc", "whsec_abc"))
    check(!BroadcastClient.verifyWebhookSecret("whsec_abc", "whsec_bad"))
    println("KOTLIN_SDK_PREVIEW_UNIT_PASS")
}
