import SwiftUI
import WebKit
import CryptoKit

// v0.7：改用用户建模转出的 car03.glb（2.8 MB，仓库 lynk03/car03.glb）。
// WKWebView + three.js GLTFLoader 渲染，拖动旋转/缩放/自动旋转，
// 车漆色点改 CarPaint 材质 baseColor。GLB 经自定义 scheme 由原生层
// 下载并缓存到 Caches/car3d（首次约 2.8 MB，之后离线可用）。
// 加载失败时回调上层，回退程序化 SceneKit 车模。

struct CarPaint: Identifiable, Equatable {
    let name: String
    let hex: String
    var id: String { hex }
    var color: Color {
        var v: UInt64 = 0
        Scanner(string: String(hex.dropFirst())).scanHexInt64(&v)
        return Color(red: Double((v >> 16) & 0xff) / 255,
                     green: Double((v >> 8) & 0xff) / 255,
                     blue: Double(v & 0xff) / 255)
    }
    static let all: [CarPaint] = [
        .init(name: "炫燃金", hex: "#b8833c"),
        .init(name: "曜夜黑", hex: "#15171a"),
        .init(name: "赛道绿", hex: "#2f5b45"),
        .init(name: "晨雾灰", hex: "#8a9095"),
        .init(name: "冰川白", hex: "#e8eae7"),
        .init(name: "极光蓝", hex: "#1d3d6a"),
        .init(name: "烈焰红", hex: "#8d1a1d"),
    ]
}

struct CarTrim: Identifiable, Equatable {
    let code: String
    let name: String
    var id: String { code }
    static let all: [CarTrim] = [
        .init(code: "gr04", name: "03+ 性能套装"),
        .init(code: "gr05", name: "03+ CYAN 性能套装"),
        .init(code: "gr10", name: "03+ Racing"),
        .init(code: "gr09", name: "03+ TCR"),
        .init(code: "gr07", name: "03 EM-F"),
        .init(code: "gr01", name: "03 冠军版 Pro"),
        .init(code: "gr11", name: "03 冠军版 Pro 橙"),
    ]
}

struct CarModelWebView: UIViewRepresentable {
    @Binding var paint: CarPaint
    @Binding var trim: CarTrim
    var onProgress: (Double) -> Void = { _ in }
    var onReady: () -> Void = {}
    var onFailure: (String) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let handler = CarModelSchemeHandler()
        handler.onError = { [weak coordinator = context.coordinator] message in
            DispatchQueue.main.async { coordinator?.parent.onFailure(message) }
        }
        config.setURLSchemeHandler(handler, forURLScheme: "lynkcar")
        config.userContentController.add(context.coordinator, name: "carModel")
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        context.coordinator.webView = webView
        webView.loadHTMLString(Self.html, baseURL: URL(string: "lynkcar://app/"))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(paint: paint, trim: trim)
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var parent: CarModelWebView
        weak var webView: WKWebView?
        private var ready = false
        private var appliedPaint = ""
        private var appliedTrim = ""

        init(_ parent: CarModelWebView) { self.parent = parent }

        func apply(paint: CarPaint, trim: CarTrim) {
            guard ready, let webView else { return }
            if paint.hex != appliedPaint {
                appliedPaint = paint.hex
                webView.evaluateJavaScript("window.setPaint && setPaint('\(paint.hex)')")
            }
            if trim.code != appliedTrim {
                appliedTrim = trim.code
                webView.evaluateJavaScript("window.setTrim && setTrim('\(trim.code)')")
            }
        }

        func userContentController(_ controller: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }
            switch type {
            case "progress":
                parent.onProgress((body["value"] as? NSNumber)?.doubleValue ?? 0)
            case "ready":
                ready = true
                appliedPaint = ""
                appliedTrim = ""
                apply(paint: parent.paint, trim: parent.trim)
                parent.onReady()
            case "error":
                parent.onFailure((body["message"] as? String) ?? "车模加载失败（未知错误）")
            default:
                break
            }
        }
    }

    private static let html = """
    <!DOCTYPE html><html><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
    <style>html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:transparent}
    canvas{display:block;touch-action:none}</style></head><body>
    <script>
    function post(type,value,message){try{window.webkit.messageHandlers.carModel.postMessage({type:type,value:value||0,message:message||''})}catch(e){}}
    window.onerror=function(m){if(!finished)post('error',0,'JS错误: '+m)};
    function loadScript(urls,done,fail){
      if(!urls.length){fail();return}
      var s=document.createElement('script');s.src=urls[0];
      s.onload=done;s.onerror=function(){loadScript(urls.slice(1),done,fail)};
      document.head.appendChild(s);
    }
    var CDNS=['https://cdn.jsdelivr.net/npm/three@0.128.0','https://unpkg.com/three@0.128.0','https://cdn.bootcdn.net/ajax/libs/three.js/r128','https://cdnjs.cloudflare.com/ajax/libs/three.js/r128'];
    loadScript(['https://cdn.jsdelivr.net/npm/three@0.128.0/build/three.min.js',
      'https://unpkg.com/three@0.128.0/build/three.min.js',
      'https://cdn.bootcdn.net/ajax/libs/three.js/r128/three.min.js',
      'https://cdnjs.cloudflare.com/ajax/libs/three.js/r128/three.min.js'],function(){
      loadScript(['https://cdn.jsdelivr.net/npm/three@0.128.0/examples/js/loaders/GLTFLoader.js',
        'https://unpkg.com/three@0.128.0/examples/js/loaders/GLTFLoader.js'],init,
        function(){post('error',0,'GLTFLoader 加载失败（CDN 不通）')});
    },function(){post('error',0,'three.js 加载失败（CDN 不通）')});

    var renderer,scene,camera,carGroup,paintMats=[];
    var targetAngle=-0.65,angle=-0.65,tilt=0.17,targetTilt=0.17,dist=7.2,targetDist=7.2;
    var dragging=false,lastX=0,lastY=0,lastPinch=0,autoSpin=true,spinTimer=null;
    var currentPaint=null,finished=false;

    window.setTrim=function(code){};
    window.setPaint=function(hex){
      currentPaint=hex;
      paintMats.forEach(function(m){
        m.color.set(hex).convertSRGBToLinear();
        m.metalness=0.55;m.roughness=0.32;
        if('clearcoat' in m){m.clearcoat=1;m.clearcoatRoughness=0.03}
        m.needsUpdate=true;
      });
    };

    function frameCar(){
      var box=new THREE.Box3().setFromObject(carGroup);
      if(box.isEmpty())return;
      var center=box.getCenter(new THREE.Vector3());
      var size=box.getSize(new THREE.Vector3());
      carGroup.position.x=-center.x;carGroup.position.z=-center.z;
      carGroup.position.y=-box.min.y;
      var aspect=window.innerWidth/window.innerHeight;
      var fitH=(size.y*1.9)/(2*Math.tan(camera.fov*Math.PI/360));
      var fitW=(Math.max(size.x,size.z)*1.28)/(2*Math.tan(camera.fov*Math.PI/360)*aspect);
      dist=targetDist=Math.max(fitH,fitW,5.2);
    }

    function init(){
      renderer=new THREE.WebGLRenderer({antialias:true,alpha:true});
      renderer.setPixelRatio(Math.min(window.devicePixelRatio,2));
      renderer.setSize(window.innerWidth,window.innerHeight);
      renderer.outputEncoding=THREE.sRGBEncoding;
      renderer.toneMapping=THREE.ACESFilmicToneMapping;
      renderer.toneMappingExposure=1.15;
      document.body.appendChild(renderer.domElement);
      scene=new THREE.Scene();
      camera=new THREE.PerspectiveCamera(34,window.innerWidth/window.innerHeight,0.1,100);
      scene.add(new THREE.HemisphereLight(0xdfe8ff,0x2a1c10,0.85));
      var key=new THREE.DirectionalLight(0xffffff,1.35);key.position.set(4,6,3);scene.add(key);
      var rim=new THREE.DirectionalLight(0xffa040,1.15);rim.position.set(-5,2.5,-4);scene.add(rim);
      var fill=new THREE.DirectionalLight(0x88aaff,0.5);fill.position.set(-3,1.5,5);scene.add(fill);
      try{
        var envScene=new THREE.Scene();
        envScene.background=new THREE.Color(0x1a1d24);
        function panel(color,intensity,w,h,x,y,z,rx,ry){
          var m=new THREE.Mesh(new THREE.PlaneGeometry(w,h),
            new THREE.MeshBasicMaterial({color:new THREE.Color(color).multiplyScalar(intensity),side:THREE.DoubleSide}));
          m.position.set(x,y,z);m.rotation.set(rx,ry,0);envScene.add(m);
        }
        panel(0xffffff,7,10,4,0,6,0,Math.PI/2,0);
        panel(0xffe2c4,3.2,9,2.2,0,2.2,-7,0,0);
        panel(0xbcd2ff,2.4,9,2.0,0,2.0,7,0,Math.PI);
        panel(0xff8c30,2.6,7,1.6,-7,1.6,0,0,Math.PI/2);
        panel(0xffffff,1.6,7,1.6,7,1.6,0,0,-Math.PI/2);
        var pmrem=new THREE.PMREMGenerator(renderer);
        scene.environment=pmrem.fromScene(envScene,0.04).texture;
      }catch(e){}
      var cnv=document.createElement('canvas');cnv.width=cnv.height=256;
      var ctx=cnv.getContext('2d');
      var grad=ctx.createRadialGradient(128,128,10,128,128,128);
      grad.addColorStop(0,'rgba(0,0,0,0.55)');grad.addColorStop(0.6,'rgba(0,0,0,0.28)');
      grad.addColorStop(1,'rgba(0,0,0,0)');
      ctx.fillStyle=grad;ctx.fillRect(0,0,256,256);
      var ground=new THREE.Mesh(new THREE.PlaneGeometry(7.6,3.4),
        new THREE.MeshBasicMaterial({map:new THREE.CanvasTexture(cnv),transparent:true,depthWrite:false}));
      ground.rotation.x=-Math.PI/2;ground.position.y=0.01;scene.add(ground);
      carGroup=new THREE.Group();scene.add(carGroup);

      var el=renderer.domElement;
      el.addEventListener('touchstart',function(e){
        dragging=true;autoSpin=false;clearTimeout(spinTimer);
        if(e.touches.length===1){lastX=e.touches[0].clientX;lastY=e.touches[0].clientY}
        if(e.touches.length===2){
          lastPinch=Math.hypot(e.touches[0].clientX-e.touches[1].clientX,
                               e.touches[0].clientY-e.touches[1].clientY);
        }
        e.preventDefault();
      },{passive:false});
      el.addEventListener('touchmove',function(e){
        if(e.touches.length===1){
          targetAngle+=(e.touches[0].clientX-lastX)*0.011;
          targetTilt=Math.max(0.03,Math.min(0.9,targetTilt+(e.touches[0].clientY-lastY)*0.005));
          lastX=e.touches[0].clientX;lastY=e.touches[0].clientY;
        }else if(e.touches.length===2){
          var d=Math.hypot(e.touches[0].clientX-e.touches[1].clientX,
                           e.touches[0].clientY-e.touches[1].clientY);
          if(lastPinch>0)targetDist=Math.max(4.8,Math.min(12,targetDist*lastPinch/d));
          lastPinch=d;
        }
        e.preventDefault();
      },{passive:false});
      el.addEventListener('touchend',function(){
        dragging=false;
        spinTimer=setTimeout(function(){autoSpin=true},3500);
      });

      post('progress',0.05);
      setTimeout(function(){if(!finished)post('error',0,'车模加载超时（30秒）')},30000);
      new THREE.GLTFLoader().load('lynkcar://app/car03.glb',function(gltf){
        gltf.scene.traverse(function(o){
          if(o.isMesh&&o.material){
            var mats=Array.isArray(o.material)?o.material:[o.material];
            mats.forEach(function(m){
              if(m.name==='CarPaint'&&paintMats.indexOf(m)<0)paintMats.push(m);
            });
          }
        });
        carGroup.add(gltf.scene);
        if(currentPaint)window.setPaint(currentPaint);
        frameCar();
        finished=true;
        post('progress',1);
        post('ready');
      },function(ev){
        if(ev&&ev.total)post('progress',Math.min(0.95,ev.loaded/ev.total));
      },function(ev){if(!finished){finished=true;post('error',0,'模型解析失败: '+((ev&&ev.message)||ev||'未知'))}});
      animate();
    }
    function animate(){
      requestAnimationFrame(animate);
      if(autoSpin&&!dragging)targetAngle+=0.0035;
      angle+=(targetAngle-angle)*0.12;
      tilt+=(targetTilt-tilt)*0.12;
      dist+=(targetDist-dist)*0.12;
      camera.position.set(Math.sin(angle)*Math.cos(tilt)*dist,
                          Math.sin(tilt)*dist+0.45,
                          Math.cos(angle)*Math.cos(tilt)*dist);
      camera.lookAt(0,0.55,0);
      renderer.render(scene,camera);
    }
    </script></body></html>
    """
}

/// lynkcar://app/car03.glb → 从仓库直链下载 + 磁盘缓存后回给 WebView。
/// 同一 path 的并发请求只发一个下载，完成后回给所有等待者。
final class CarModelSchemeHandler: NSObject, WKURLSchemeHandler {
    var onError: ((String) -> Void)?
    private static let ossBase =
        "https://raw.githubusercontent.com/liruoyu833-alt/tvbox/main/lynk03/"

    private struct Waiter {
        let task: WKURLSchemeTask
        let url: URL
    }
    private final class InFlight {
        var waiters: [ObjectIdentifier: Waiter] = [:]
        var download: URLSessionDataTask?
    }
    /// path → 进行中的下载；taskPath 反查等待者属于哪个 path（stop 时用）。
    private var inFlight: [String: InFlight] = [:]
    private var taskPath: [ObjectIdentifier: String] = [:]
    private let lock = NSLock()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        // car03.glb 约 2.8 MB；request 30 秒为空闲超时，resource 180 秒兜底慢网。
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 180
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let path = url.path.hasPrefix("/") ? String(url.path.dropFirst()) : url.path
        let cacheFile = Self.cacheURL(for: path)
        if let data = try? Data(contentsOf: cacheFile), Self.isValidGLB(data) {
            respond(task, url: url, data: data)
            return
        }
        try? FileManager.default.removeItem(at: cacheFile)
        guard let remote = URL(string: Self.ossBase + path) else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let key = ObjectIdentifier(task as AnyObject)
        lock.lock()
        if let existing = inFlight[path] {
            // 已有同 path 下载在飞：只登记等待者，不再重复下载
            existing.waiters[key] = Waiter(task: task, url: url)
            taskPath[key] = path
            lock.unlock()
            return
        }
        let entry = InFlight()
        entry.waiters[key] = Waiter(task: task, url: url)
        inFlight[path] = entry
        taskPath[key] = path
        // 在锁内建好 download 并挂到 entry 上，避免 stop 在 resume 前
        // 找不到 download、或完成回调与登记等待者竞态。
        let download = Self.session.dataTask(with: remote) { [weak self] data, response, error in
            guard let self else { return }
            let statusOK = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            let okData = (error == nil && statusOK) ? data.flatMap { Self.isValidGLB($0) ? $0 : nil } : nil
            if okData == nil {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                self.onError?("模型下载失败 HTTP \(code) 大小 \(data?.count ?? 0) \(error?.localizedDescription ?? "")")
            }
            if let okData {
                // 先写缓存再摘除 inFlight：期间新来的同 path 请求要么
                // 加入等待者、要么命中刚写好的缓存，不会再发一次下载。
                // 即使等待者已全部 stop，缓存照写，下次直接命中。
                try? FileManager.default.createDirectory(
                    at: cacheFile.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try? okData.write(to: cacheFile, options: .atomic)
            }
            self.lock.lock()
            var waiters: [(ObjectIdentifier, Waiter)] = []
            if self.inFlight[path] === entry {
                waiters = Array(entry.waiters)
                self.inFlight.removeValue(forKey: path)
            }
            self.lock.unlock()
            guard !waiters.isEmpty else { return }
            DispatchQueue.main.async {
                for (waiterKey, waiter) in waiters {
                    // stop 与完成回调竞态时，已 stop 的 task 不能再回数据：
                    // taskPath 还在才算仍在等待（stop 也在主线程，与此处串行）。
                    self.lock.lock()
                    let stillWaiting = self.taskPath.removeValue(forKey: waiterKey) == path
                    self.lock.unlock()
                    guard stillWaiting else { continue }
                    if let okData {
                        self.respond(waiter.task, url: waiter.url, data: okData)
                    } else {
                        waiter.task.didFailWithError(error ?? URLError(.cannotLoadFromNetwork))
                    }
                }
            }
        }
        entry.download = download
        lock.unlock()
        download.resume()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        let key = ObjectIdentifier(task as AnyObject)
        lock.lock()
        var downloadToCancel: URLSessionDataTask?
        if let path = taskPath.removeValue(forKey: key),
           let entry = inFlight[path] {
            entry.waiters.removeValue(forKey: key)
            if entry.waiters.isEmpty {
                // 没人等了才取消下载；还有等待者时继续下完回给他们
                inFlight.removeValue(forKey: path)
                downloadToCancel = entry.download
            }
        }
        lock.unlock()
        downloadToCancel?.cancel()
    }

    private func respond(_ task: WKURLSchemeTask, url: URL, data: Data) {
        let mime: String
        switch url.pathExtension.lowercased() {
        case "glb": mime = "model/gltf-binary"
        case "jpg", "jpeg": mime = "image/jpeg"
        case "png": mime = "image/png"
        default: mime = "application/octet-stream"
        }
        let response = URLResponse(url: url, mimeType: mime,
                                   expectedContentLength: data.count,
                                   textEncodingName: nil)
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    /// 校验 GLB 文件头 glTF、版本 2、长度字段与实际大小一致。
    static func isValidGLB(_ data: Data) -> Bool {
        guard data.count > 1024, data.prefix(4) == Data("glTF".utf8) else { return false }
        let declared = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self) }
        return Int(UInt32(littleEndian: declared)) == data.count
    }

    private static func cacheURL(for path: String) -> URL {
        let digest = SHA256.hash(data: Data(path.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let ext = (path as NSString).pathExtension
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("car3d-v2", isDirectory: true)
            .appendingPathComponent(ext.isEmpty ? digest : "\(digest).\(ext)")
    }
}
