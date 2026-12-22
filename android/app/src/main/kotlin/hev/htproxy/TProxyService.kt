package hev.htproxy

// The name and all four signatures are part of hev's JNI ABI.
object TProxyService {
    init { System.loadLibrary("hev-socks5-tunnel") }

    external fun TProxyStartService(path: String, fd: Int): Boolean
    external fun TProxyStopService(): Boolean
    external fun TProxyIsRunning(): Boolean
    external fun TProxyGetStats(): LongArray
}
