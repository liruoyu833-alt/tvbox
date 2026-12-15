import SwiftUI
import WebKit
import CryptoKit

// v0.6：2023 款领克 03 官方 3D 车模（GLB 部件 + 目录材质）。
// WKWebView + three.js（CDN，jsdelivr 优先、unpkg 回退）渲染，
// 支持拖动旋转、自动旋转、7 种车漆与配置切换。
// 官方 OSS 无 CORS 头，GLB/贴图经自定义 scheme 由原生层下载并缓存到
// Caches/car3d（首次约 32 MB，之后离线可用）。加载失败时回调上层，
// 回退到程序化 SceneKit 车模。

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
    var onFailure: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(CarModelSchemeHandler(), forURLScheme: "lynkcar")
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
                parent.onFailure()
            default:
                break
            }
        }
    }

    private static var html: String {
        htmlTemplate.replacingOccurrences(of: "__CATALOG__", with: CarModelData.catalogJSON)
    }

    private static let htmlTemplate = """
    <!DOCTYPE html><html><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
    <style>html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:transparent}
    canvas{display:block;touch-action:none}</style></head><body>
    <script>
    var CATALOG = __CATALOG__;
    function post(type,value){try{window.webkit.messageHandlers.carModel.postMessage({type:type,value:value||0})}catch(e){}}
    function loadScript(urls,done,fail){
      if(!urls.length){fail();return}
      var s=document.createElement('script');s.src=urls[0];
      s.onload=done;s.onerror=function(){loadScript(urls.slice(1),done,fail)};
      document.head.appendChild(s);
    }
    var CDNS=['https://cdn.jsdelivr.net/npm/three@0.128.0','https://unpkg.com/three@0.128.0'];
    loadScript(CDNS.map(function(c){return c+'/build/three.min.js'}),function(){
      loadScript(CDNS.map(function(c){return c+'/examples/js/loaders/GLTFLoader.js'}),init,function(){post('error')});
    },function(){post('error')});

    var renderer,scene,camera,carGroup,paintMats=[],trimMats=[];
    var targetAngle=-0.65,angle=-0.65,tilt=0.17,targetTilt=0.17,dist=7.2,targetDist=7.2;
    var dragging=false,lastX=0,lastY=0,lastPinch=0,autoSpin=true,spinTimer=null;
    var currentTrim=CATALOG.trim,currentPaint=null;

    function makeMaterial(def,isPaint){
      var p=def.pbrMetallicRoughness||{};
      var m=new THREE.MeshPhysicalMaterial({
        metalness:(p.metallicFactor!=null?p.metallicFactor:1),
        roughness:(p.roughnessFactor!=null?p.roughnessFactor:1)
      });
      var bc=p.baseColorFactor||[1,1,1,1];
      m.color.setRGB(bc[0],bc[1],bc[2]);
      if(bc[3]<1){m.transparent=true;m.opacity=bc[3]}
      if(def.alphaMode==='BLEND'){m.transparent=true}
      if(def.alphaCutoff!=null){m.alphaTest=def.alphaCutoff}
      if(def.doubleSided){m.side=THREE.DoubleSide}
      if(def.emissiveFactor){m.emissive.setRGB(def.emissiveFactor[0],def.emissiveFactor[1],def.emissiveFactor[2])}
      var cc=def.extensions&&def.extensions.KHR_materials_clearcoat;
      if(cc){m.clearcoat=cc.clearcoatFactor||0;m.clearcoatRoughness=cc.clearcoatRoughnessFactor||0}
      function tex(slot,field,srgb){
        if(!slot)return;
        var t=CATALOG.textures[slot.index];if(!t)return;
        var url='lynkcar://app/'+t.file;
        var texDone=false;
        setTimeout(function(){if(!texDone){texDone=true;post('texerror',0)}},15000);
        new THREE.TextureLoader().load(url,function(tx){
          if(texDone)return;texDone=true;
          tx.flipY=false;tx.wrapS=tx.wrapT=THREE.RepeatWrapping;
          if(srgb)tx.encoding=THREE.sRGBEncoding;
          m[field]=tx;m.needsUpdate=true;
          (m.userData.clones||[]).forEach(function(c){c[field]=tx;c.needsUpdate=true});
        },undefined,function(){if(!texDone){texDone=true;post('texerror',0)}});
      }
      tex(p.baseColorTexture,'map',true);
      tex(def.normalTexture,'normalMap',false);
      m.aoMapIntensity=0.75;tex(def.occlusionTexture,'aoMap',false);
      tex(def.emissiveTexture,'emissiveMap',true);
      if(isPaint)paintMats.push(m);
      return m;
    }
    var baseMats=null;
    function materialFor(index){
      if(!baseMats){
        baseMats=CATALOG.materials.map(function(def,i){
          return makeMaterial(def,CATALOG.paint.indexOf(i)>=0);
        });
      }
      return baseMats[index];
    }
    function applyTrim(){
      trimMats.forEach(function(e){
        e.obj.visible=(!e.trims||e.trims.indexOf(currentTrim)>=0);
      });
    }
    window.setTrim=function(code){currentTrim=code;applyTrim()};
    window.setPaint=function(hex){
      currentPaint=hex;
      paintMats.forEach(function(m){
        m.color.set(hex).convertSRGBToLinear();
        m.metalness=0.55;m.roughness=0.32;m.clearcoat=1;m.clearcoatRoughness=0.03;
      });
    };

    function applyPart(gltf,part){
      // prims[0] 是 GLB 节点索引（已实测：GLB 无材质、节点数>mesh数）。
      // three r128 associations 格式 {type:'nodes',index}，挂在节点对象上；
      // 多 primitive 时节点是 Group，子 mesh 顺序即 primitive 顺序。
      var assoc=gltf.parser.associations;
      var byNode={};
      gltf.scene.traverse(function(o){
        var a=assoc?assoc.get(o):null;
        if(a&&a.type==='nodes'){
          var meshes=[];
          o.traverse(function(c){if(c.isMesh)meshes.push(c)});
          byNode[a.index]=meshes.map(function(m,i){return {obj:m,prim:i}});
        }
        if(o.isMesh){
          var g=o.geometry;
          if(g&&g.attributes&&g.attributes.uv1&&!g.attributes.uv2){
            g.setAttribute('uv2',g.attributes.uv1);
          }
        }
      });
      var matched=0;
      part.prims.forEach(function(prim){
        var nodeIdx=prim[0],primIdx=prim[1],matIdx=prim[2],trims=prim[3],over=prim[4];
        if(over&&over[currentTrim]!=null)matIdx=over[currentTrim];
        var entries=(byNode[nodeIdx]||[]).filter(function(e){return e.prim===primIdx});
        if(!entries.length)entries=byNode[nodeIdx]||[];
        entries.forEach(function(e){
          matched++;
          var o=e.obj;
          var base=materialFor(matIdx);
          var mat=base.clone();
          (base.userData.clones=base.userData.clones||[]).push(mat);
          ['map','normalMap','aoMap','emissiveMap'].forEach(function(f){
            if(base[f])mat[f]=base[f];
          });
          if(CATALOG.paint.indexOf(matIdx)>=0)paintMats.push(mat);
          trimMats.push({obj:o,trims:trims});
          o.material=mat;
          o.castShadow=false;o.receiveShadow=false;
        });
      });
      if(!matched)post('texerror',0);
      if(currentPaint)window.setPaint(currentPaint);
      applyTrim();
      carGroup.add(gltf.scene);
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
      // 程序化环境贴图：金属/车漆没有 envmap 会发灰发白
      try{
        var envScene=new THREE.Scene();
        envScene.background=new THREE.Color(0x1a1d24);
        function panel(color,intensity,w,h,x,y,z,rx,ry){
          var m=new THREE.Mesh(new THREE.PlaneGeometry(w,h),
            new THREE.MeshBasicMaterial({color:new THREE.Color(color).multiplyScalar(intensity),side:THREE.DoubleSide}));
          m.position.set(x,y,z);m.rotation.set(rx,ry,0);envScene.add(m);
        }
        panel(0xffffff,7,10,4,0,6,0,Math.PI/2,0);        // 顶部柔光箱
        panel(0xffe2c4,3.2,9,2.2,0,2.2,-7,0,0);          // 后方暖光带
        panel(0xbcd2ff,2.4,9,2.0,0,2.0,7,0,Math.PI);     // 前方冷光带
        panel(0xff8c30,2.6,7,1.6,-7,1.6,0,0,Math.PI/2);  // 左侧橙轮廓
        panel(0xffffff,1.6,7,1.6,7,1.6,0,0,-Math.PI/2);  // 右侧白光
        var pmrem=new THREE.PMREMGenerator(renderer);
        scene.environment=pmrem.fromScene(envScene,0.04).texture;
      }catch(e){}
      // 地面光晕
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

      var loader=new THREE.GLTFLoader();
      var parts=CATALOG.parts.slice().sort(function(a,b){
        return (a.role==='cabin'?1:0)-(b.role==='cabin'?1:0);
      });
      var total=parts.length,done=0,loaded=0,finished=false;
      function finish(){
        if(finished)return;finished=true;
        post('progress',1);
        if(!loaded){post('error');return}
        var box=new THREE.Box3().setFromObject(carGroup);
        var center=box.getCenter(new THREE.Vector3());
        var size=box.getSize(new THREE.Vector3());
        carGroup.position.x=-center.x;carGroup.position.z=-center.z;
        carGroup.position.y=-box.min.y;
        var aspect=window.innerWidth/window.innerHeight;
        var fitH=(size.y*1.9)/(2*Math.tan(camera.fov*Math.PI/360));
        var fitW=(Math.max(size.x,size.z)*1.28)/(2*Math.tan(camera.fov*Math.PI/360)*aspect);
        dist=targetDist=Math.max(fitH,fitW,5.2);
        post('ready');
      }
      // 全局兜底：无论如何 25 秒后显示已加载部分，绝不无限卡进度
      setTimeout(finish,25000);
      parts.forEach(function(part){
        var settled=false;
        function settle(ok){
          if(settled)return;settled=true;
          if(ok)loaded++;
          done++;post('progress',done/total);
          if(done===total)finish();
        }
        // 单部件 15 秒超时跳过（内饰等失败不阻塞整车）；迟到部件仍补上
        setTimeout(function(){settle(false)},15000);
        loader.load('lynkcar://app/'+part.file,function(gltf){
          applyPart(gltf,part);
          settle(true);
        },undefined,function(){settle(false)});
      });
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

/// lynkcar://app/<官方 OSS 相对路径> → 原生下载 + 磁盘缓存后回给 WebView。
final class CarModelSchemeHandler: NSObject, WKURLSchemeHandler {
    private static let ossBase =
        "https://activity-oss-prod.oss-cn-hangzhou.aliyuncs.com/lynkco-hall-web/v17/"
    private var tasks: [ObjectIdentifier: URLSessionDataTask] = [:]
    private let lock = NSLock()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: config)
    }()

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let path = url.path.hasPrefix("/") ? String(url.path.dropFirst()) : url.path
        let cacheFile = Self.cacheURL(for: path)
        if let data = try? Data(contentsOf: cacheFile), !data.isEmpty {
            respond(task, url: url, data: data)
            return
        }
        guard let remote = URL(string: Self.ossBase + path) else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let key = ObjectIdentifier(task as AnyObject)
        let download = Self.session.dataTask(with: remote) { [weak self] data, response, error in
            self?.lock.lock()
            self?.tasks.removeValue(forKey: key)
            self?.lock.unlock()
            let statusOK = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            if let data, !data.isEmpty, error == nil, statusOK {
                try? FileManager.default.createDirectory(
                    at: cacheFile.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try? data.write(to: cacheFile, options: .atomic)
                DispatchQueue.main.async { self?.respond(task, url: url, data: data) }
            } else {
                DispatchQueue.main.async {
                    task.didFailWithError(error ?? URLError(.cannotLoadFromNetwork))
                }
            }
        }
        lock.lock()
        tasks[key] = download
        lock.unlock()
        download.resume()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        let key = ObjectIdentifier(task as AnyObject)
        lock.lock()
        tasks.removeValue(forKey: key)?.cancel()
        lock.unlock()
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

    private static func cacheURL(for path: String) -> URL {
        let digest = SHA256.hash(data: Data(path.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let ext = (path as NSString).pathExtension
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("car3d", isDirectory: true)
            .appendingPathComponent(ext.isEmpty ? digest : "\(digest).\(ext)")
    }
}
