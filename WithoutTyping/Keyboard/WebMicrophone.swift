import WithoutTypingCore
import UIKit
import WebKit

/// WKUserContentController 會強引用 handler，用弱引用包一層避免循環引用。
private final class WeakHandler: NSObject, WKScriptMessageHandler {
  weak var target: WKScriptMessageHandler?
  init(_ t: WKScriptMessageHandler) { target = t }
  func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
    target?.userContentController(c, didReceive: m)
  }
}

final class WebMicrophone: NSObject, WKScriptMessageHandler, WKUIDelegate {
  private var webView: WKWebView?
  private var session = 0
  private(set) var pcm = Data()  // 16kHz mono Int16 little-endian
  private(set) var gotRealSamples = false
  private var heartbeat: Timer?
  private var startWallClock: Date?
  private(set) var firstNonZeroMs: Int?
  private(set) var maxRMS: Float = 0
  var onLevel: ((Float) -> Void)?
  var onEvent: ((String) -> Void)?  // started / stopped / ended / deadman / error:...

  /// viewDidLoad 與每次 view 重建時呼叫：一律換一個全新的 web view。
  func install(in view: UIView) {
    webView?.removeFromSuperview()
    let cfg = WKWebViewConfiguration()
    cfg.allowsInlineMediaPlayback = true
    cfg.mediaTypesRequiringUserActionForPlayback = []
    cfg.userContentController.add(WeakHandler(self), name: "mic")
    let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: cfg)
    wv.alpha = 0.02  // 不可 isHidden，也不可移出 window
    wv.isUserInteractionEnabled = false
    wv.uiDelegate = self
    view.addSubview(wv)
    // getUserMedia 只在安全來源可用：給一個 https 的 baseURL（不會真的連線）
    wv.loadHTMLString(Self.page, baseURL: URL(string: "https://withouttyping-mic.invalid/"))
    webView = wv
  }

  func start() {
    session += 1
    pcm.removeAll(keepingCapacity: true)
    gotRealSamples = false
    firstNonZeroMs = nil
    maxRMS = 0
    startWallClock = Date()
    webView?.evaluateJavaScript("startCapture(\(session))")
    heartbeat?.invalidate()
    heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      self?.webView?.evaluateJavaScript("heartbeat()")
    }
  }

  func stop() -> Data {
    heartbeat?.invalidate()
    heartbeat = nil
    webView?.evaluateJavaScript("stopCapture()")
    session += 1  // 之後才到的舊編號訊息一律丟掉
    return pcm
  }

  /// 探針指標：樣本數、非零樣本比例、最大 RMS、收到第一個非零樣本的毫秒數。
  var metricsText: String {
    let total = pcm.count / 2
    var nonZero = 0
    pcm.withUnsafeBytes { raw in
      for s in raw.bindMemory(to: Int16.self) where s != 0 { nonZero += 1 }
    }
    let ratio = total > 0 ? Double(nonZero) / Double(total) : 0
    return String(
      format: "樣本 %d・非零 %.1f%%・最大 RMS %.4f・首個非零 %@ms",
      total, ratio * 100, maxRMS,
      firstNonZeroMs.map(String.init) ?? "—")
  }

  /// 把 PCM 存成 16kHz mono Int16 wav 到 App Group 的 probe/ 資料夾，回傳檔名（失敗回 nil）。
  func saveWavToAppGroup() -> String? {
    guard
      let dir = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: WithoutTypingAppGroup.identifier)?
        .appendingPathComponent("probe", isDirectory: true)
    else { return nil }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let name = "probe-\(Self.timestamp()).wav"
    let url = dir.appendingPathComponent(name)
    var wav = Data()
    wav.append(contentsOf: [UInt8]("RIFF".utf8))
    wav.append(contentsOf: withUnsafeBytes(of: UInt32(36 + pcm.count).littleEndian) { Array($0) })
    wav.append(contentsOf: [UInt8]("WAVEfmt ".utf8))
    wav.append(contentsOf: withUnsafeBytes(of: UInt32(16).littleEndian) { Array($0) })
    wav.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) })
    wav.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) })
    wav.append(contentsOf: withUnsafeBytes(of: UInt32(16000).littleEndian) { Array($0) })
    wav.append(contentsOf: withUnsafeBytes(of: UInt32(32000).littleEndian) { Array($0) })
    wav.append(contentsOf: withUnsafeBytes(of: UInt16(2).littleEndian) { Array($0) })
    wav.append(contentsOf: withUnsafeBytes(of: UInt16(16).littleEndian) { Array($0) })
    wav.append(contentsOf: [UInt8]("data".utf8))
    wav.append(contentsOf: withUnsafeBytes(of: UInt32(pcm.count).littleEndian) { Array($0) })
    wav.append(pcm)
    do {
      try wav.write(to: url)
      return name
    } catch { return nil }
  }

  private static func timestamp() -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyyMMdd-HHmmss"
    return f.string(from: Date())
  }

  // 只允許麥克風；這會略過 WebKit 自己的權限詢問，系統層仍以主 App 的麥克風權限為準
  func webView(
    _ webView: WKWebView,
    requestMediaCapturePermissionFor origin: WKSecurityOrigin,
    initiatedByFrame frame: WKFrameInfo,
    type: WKMediaCaptureType,
    decisionHandler: @escaping (WKPermissionDecision) -> Void
  ) {
    decisionHandler(type == .microphone ? .grant : .deny)
  }

  func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
    guard let d = m.body as? [String: Any], let type = d["type"] as? String else { return }
    if let s = d["session"] as? Int, s != session { return }  // 舊編號
    switch type {
    case "audio":
      guard let b64 = d["data"] as? String, let chunk = Data(base64Encoded: b64) else { return }
      if !gotRealSamples {
        let hasNonZero = chunk.withUnsafeBytes {
          $0.bindMemory(to: Int16.self).contains { $0 != 0 }
        }
        if hasNonZero {
          gotRealSamples = true
          if let t0 = startWallClock { firstNonZeroMs = Int(Date().timeIntervalSince(t0) * 1000) }
        }
      }
      pcm.append(chunk)
      if let rms = d["rms"] as? Double {
        maxRMS = max(maxRMS, Float(rms))
        onLevel?(Float(rms))
      }
    case "error":
      onEvent?("error:\(d["msg"] as? String ?? "?")")
    default:
      onEvent?(type)
    }
  }

  /// 給 ASR（P-B 用，P-A 先備著不用）：Int16 → Float（-1...1）
  static func floats(from pcm: Data) -> [Float] {
    pcm.withUnsafeBytes { raw in raw.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
  }

  static let page = """
    <!doctype html><html><body><script>
    let ctx=null, stream=null, node=null, src=null, session=0, lastBeat=Date.now(), buf=[];
    function post(m){ window.webkit.messageHandlers.mic.postMessage(m);}
    function b64(i16){ let s=''; const u=new Uint8Array(i16.buffer);
    for(let i=0;i<u.length;i+=0x8000){ s+=String.fromCharCode.apply(null,u.subarray(i,i+0x8000));} return btoa(s);}
    async function prewarm(){ try{ await navigator.mediaDevices.enumerateDevices(); post({type:'ready'});}
    catch(e){ post({type:'error',msg:String(e)});}}
    async function startCapture(id){
    session=id; lastBeat=Date.now();
    try{
    if(navigator.audioSession) navigator.audioSession.type='play-and-record';
    const s=await navigator.mediaDevices.getUserMedia({audio:{channelCount:1,echoCancellation:false,noiseSuppression:false}});
    if(session!==id){ s.getTracks().forEach(t=>t.stop()); return;}
    stream=s; ctx=new AudioContext();
    src=ctx.createMediaStreamSource(s); node=ctx.createScriptProcessor(4096,1,1);
    const ratio=ctx.sampleRate/16000;
    node.onaudioprocess=(e)=>{
    const inp=e.inputBuffer.getChannelData(0), n=Math.floor(inp.length/ratio), out=new Int16Array(n); let sum=0;
    for(let i=0;i<n;i++){ const a0=Math.floor(i*ratio), a1=Math.min(inp.length,Math.floor((i+1)*ratio));
    let acc=0; for(let j=a0;j<a1;j++) acc+=inp[j]; let v=(a1>a0)?acc/(a1-a0):0; sum+=v*v;
    v=Math.max(-1,Math.min(1,v)); out[i]=v<0?v*0x8000:v*0x7fff;}
    post({type:'audio',session:id,data:b64(out),rms:Math.sqrt(sum/Math.max(n,1))});
    };
    src.connect(node); node.connect(ctx.destination);
    s.getAudioTracks()[0].onended=()=>post({type:'ended',session:id});
    post({type:'started',session:id,rate:ctx.sampleRate});
    }catch(e){ post({type:'error',session:id,msg:String(e)});}
    }
    function stopCapture(){ session=-1;
    try{ node&&node.disconnect(); src&&src.disconnect(); stream&&stream.getTracks().forEach(t=>t.stop()); ctx&&ctx.close();}catch(e){}
    node=src=stream=ctx=null; post({type:'stopped'});}
    function heartbeat(){ lastBeat=Date.now();}
    setInterval(()=>{ if(stream && Date.now()-lastBeat>3000){ stopCapture(); post({type:'deadman'});}},500);
    window.addEventListener('pagehide',stopCapture);
    prewarm();
    </script></body></html>
    """
}
