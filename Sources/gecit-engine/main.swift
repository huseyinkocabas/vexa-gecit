import Foundation
import GecitCore

// gecit-engine: loopback-only HTTP proxy + PAC server that applies a DPI strategy to the
// first TLS record of supported service connections. Runs as the user, never as root.

setvbuf(stdout, nil, _IOLBF, 0)
signal(SIGPIPE, SIG_IGN)

// Uygulamadan başlatılan süreçler launchd'nin 256 dosya tanıtıcısı sınırını devralır; bu
// ~120 tünelde yeni bağlantıları sessizce düşürür. Yumuşak sınırı makul bir değere çıkar.
var fileLimit = rlimit()
if getrlimit(RLIMIT_NOFILE, &fileLimit) == 0 {
    let wanted = min(fileLimit.rlim_max, 8192)
    if fileLimit.rlim_cur < wanted {
        fileLimit.rlim_cur = wanted
        _ = setrlimit(RLIMIT_NOFILE, &fileLimit)
    }
}

func usage() -> Never {
    print("""
    Kullanım: gecit-engine [--port N] [--strategy \(Strategy.allCases.map(\.rawValue).joined(separator: "|"))]
                           [--doh cloudflare|google] [--ipv6] [--parent-pid PID] [--verbose] [--log-file YOL]
                           [--roblox] [--no-discord] [--native-bridge] [--allow-any-host]   (sonuncusu yalnızca ölçüm için)
    Kontrol uç noktaları GECIT_TOKEN ortam değişkenindeki değeri X-Gecit-Token başlığında ister.
    """)
    exit(2)
}

var config = EngineConfig(
    port: Gecit.defaultPort,
    strategy: .tlsRecordSNI,
    provider: .cloudflare,
    includeIPv6: false,
    allowAnyHost: false,
    token: ProcessInfo.processInfo.environment["GECIT_TOKEN"] ?? UUID().uuidString
)
var parentPID: pid_t?

var args = CommandLine.arguments.dropFirst().makeIterator()
while let arg = args.next() {
    switch arg {
    case "--port": guard let v = args.next().flatMap(UInt16.init) else { usage() }; config.port = v
    case "--strategy": guard let v = args.next().flatMap(Strategy.init(rawValue:)) else { usage() }; config.strategy = v
    case "--doh": guard let v = args.next().flatMap(DoHProvider.init(rawValue:)) else { usage() }; config.provider = v
    case "--ipv6": config.includeIPv6 = true
    case "--roblox": config.scope.robloxEnabled = true
    case "--no-discord": config.scope.discordEnabled = false
    case "--native-bridge": config.nativeBridge = true; config.scope.robloxEnabled = true
    case "--allow-any-host": config.allowAnyHost = true
    case "--parent-pid": guard let v = args.next().flatMap(Int32.init) else { usage() }; parentPID = v
    case "--verbose": Log.verbose = true
    case "--log-file":
        guard let v = args.next() else { usage() }
        if !Log.openFile(v) { Log.warn("kayıt dosyası açılamadı: \(v)") }
    default: usage()
    }
}

// Main engine exits with Geçit; the native bridge falls back and follows Roblox.
let server = ProxyServer(config: config)
var parentWatch: DispatchSourceProcess?
if let parentPID, config.nativeBridge {
    server.watchNativeOwner(parentPID)
} else if let parentPID {
    if kill(parentPID, 0) != 0 { exit(0) }
    let src = DispatchSource.makeProcessSource(identifier: parentPID, eventMask: .exit, queue: .main)
    src.setEventHandler { exit(0) }
    src.resume()
    parentWatch = src
}

do {
    try server.start(
        onReady: { print("READY port=\(config.port) strategy=\(config.strategy.rawValue) pid=\(getpid())") },
        onFailure: { err in
            Log.warn("dinleyici başarısız: \(err)")
            exit(3)
        }
    )
} catch {
    Log.warn("başlatılamadı: \(error)")
    exit(3)
}

for sig in [SIGTERM, SIGINT] {
    signal(sig, SIG_IGN)
    let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    s.setEventHandler { exit(0) }
    s.resume()
    _ = Unmanaged.passRetained(s as AnyObject)
}

dispatchMain()
