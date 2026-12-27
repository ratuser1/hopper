package io.github.ratuser1.hopper

import android.app.Activity
import android.content.Intent
import android.os.Bundle

// Keep MainActivity independent of the lifetime of either launcher alias.
class LauncherActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        startActivity(Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            // Android also finishes tasks whose base intent points to a disabled alias.
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        })
        finish()
    }
}
