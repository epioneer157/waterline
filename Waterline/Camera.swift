import SwiftUI
import UIKit
import JavaScriptCore
import AVFoundation

private final class BottlePreview: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

struct Camera: View {
    let finish: (UIImage?) -> Void
    @StateObject private var capture = BottleCapture()

    var body: some View {
        ZStack(alignment: .bottom) {
            LiveBottlePreview(session: capture.session).ignoresSafeArea()
            if let problem = capture.problem {
                Text(problem).multilineTextAlignment(.center).padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ZStack {
                Button { capture.takePhoto(finish) } label: {
                    Circle().fill(.white).padding(5)
                        .overlay(Circle().stroke(.white, lineWidth: 3))
                        .frame(width: 72, height: 72)
                }.accessibilityLabel("Take bottle photo").disabled(!capture.ready)
                    .opacity(capture.ready ? 1 : 0.45)
                HStack {
                    Button("Cancel") { finish(nil) }
                        .padding(12).background(.black.opacity(0.65), in: Capsule())
                    Spacer()
                }
            }.padding(.horizontal, 20).padding(.bottom, 12)
        }.foregroundStyle(.white).background(.black).statusBarHidden()
        .task { await capture.start() }
        .onDisappear { capture.stop() }
    }
}

private struct LiveBottlePreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> BottlePreview {
        let view = BottlePreview()
        view.preview.videoGravity = .resizeAspectFill
        view.preview.session = session
        return view
    }
    func updateUIView(_ view: BottlePreview, context: Context) {}
}

private final class BottleCapture: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "waterline.capture")
    private let output = AVCapturePhotoOutput()
    @Published private(set) var ready = false
    @Published private(set) var problem: String?
    private var completion: ((UIImage?) -> Void)?

    @MainActor func start() async {
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        guard !Task.isCancelled else { return }
        guard granted else {
            problem = "Allow camera access in iPhone Settings to take a bottle photo."
            return
        }
        queue.async { [self] in
            session.beginConfiguration()
            session.sessionPreset = .photo
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input), session.canAddOutput(output) else {
                session.commitConfiguration()
                DispatchQueue.main.async { self.problem = "The camera is unavailable." }
                return
            }
            session.addInput(input)
            session.addOutput(output)
            session.commitConfiguration()
            session.startRunning()
            DispatchQueue.main.async { self.ready = true }
        }
    }

    func stop() {
        completion = nil
        queue.async { [self] in if session.isRunning { session.stopRunning() } }
    }

    func takePhoto(_ finish: @escaping (UIImage?) -> Void) {
        guard ready else { return }
        ready = false
        completion = finish
        queue.async { [self] in
            if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let image = photo.fileDataRepresentation().flatMap { UIImage(data: $0) }
        DispatchQueue.main.async {
            guard let finish = self.completion else { return }
            self.completion = nil
            if let image, error == nil { finish(image) }
            else { self.ready = true; self.problem = "Couldn’t take that photo. Try again." }
        }
    }
}
struct PhotoReview:View{
    @EnvironmentObject var store:Store
    
    let image:UIImage
    let close:()->Void
    @State private var top=0.15
    @State private var base=0.9
    @State private var surface=0.5
    @State private var adjusting=false
    @State private var ready=false
    @State private var hint: ScanHint?
    @State private var detectedBounds: ClosedRange<Double>?
    private var remaining:Int { Int((Double(store.data.capacity)*(base-surface)/(base-top)).rounded()) }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Review water level").panelTitle()
            Text("Drag the yellow line to the water surface if the estimate is off.").foregroundStyle(muted)
            Image(uiImage:image).resizable().aspectRatio(contentMode:.fit)
                .overlay{GeometryReader{g in
                    Rectangle().fill(.white).frame(height:2).position(x:g.size.width/2,y:g.size.height*top)
                    Rectangle().fill(.white).frame(height:2).position(x:g.size.width/2,y:g.size.height*base)
                    Text("\(max(0,store.data.level-remaining)) fl oz drunk").font(.caption.bold()).foregroundStyle(.black).padding(6).background(.yellow,in:Capsule())
                        .frame(maxWidth:.infinity).background(alignment:.center){Rectangle().fill(.yellow).frame(height:2)}
                        .frame(width:g.size.width*0.65,height:44).contentShape(Rectangle())
                        .position(x:g.size.width/2,y:g.size.height*surface)
                        .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("photo")).onChanged{v in surface=min(base,max(top,v.location.y/g.size.height))})
                }.coordinateSpace(name:"photo")}
            Text("Adjust waterline")
            Slider(value:$surface,in:top...base)
            DisclosureGroup("Set bottle bounds manually",isExpanded:$adjusting){
                Text("Full level"); Slider(value:$top,in:0...(base-0.02)).onChange(of:top){_,n in surface=max(n,surface)}
                Text("Empty level"); Slider(value:$base,in:(top+0.02)...1).onChange(of:base){_,n in surface=min(n,surface)}
            }
            Button("Save drink"){var confirmed = detectedBounds == (top...base) ? hint : nil
                confirmed?.surface = (surface-top)/(base-top)
                store.log(remaining, scanHint:confirmed);close()}.yellowSave().disabled(!ready || remaining>=store.data.level)
            Button("Cancel"){close()}.buttonStyle(ActionStyle())
        }.padding(21).onAppear{estimate()}
    }
    private func estimate(){
        defer{ready=true}
        let ratio=360/max(image.size.width,image.size.height)
        let w=max(1,Int(image.size.width*ratio)),h=max(1,Int(image.size.height*ratio))
        let size=CGSize(width:w,height:h)
        let format=UIGraphicsImageRendererFormat();format.scale=1
        let upright=UIGraphicsImageRenderer(size:size,format:format).image{_ in image.draw(in:CGRect(origin:.zero,size:size))}
        var bytes=[UInt8](repeating:0,count:w*h*4)
        guard let cg=upright.cgImage,let url=Bundle.main.url(forResource:"detect",withExtension:"js"),let code=try? String(contentsOf:url,encoding:.utf8),let js=JSContext() else{adjusting=true;return}
        let rendered=bytes.withUnsafeMutableBytes{buffer -> Bool in
            guard let ctx=CGContext(data:buffer.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return false}
            ctx.draw(cg,in:CGRect(origin:.zero,size:size));return true
        }
        guard rendered else{adjusting=true;return}
        js.evaluateScript(code)
        var arguments:[Any] = [bytes,w,h]
        if let prior=store.data.scanHint {
            arguments.append(["profile":prior.profile,"aspect":prior.aspect,"surface":prior.surface] as [String:Any])
        }
        guard let value=js.objectForKeyedSubscript("measureBottle")?.call(withArguments:arguments),let found=value.toDictionary(),let a=found["top"] as? NSNumber,let b=found["base"] as? NSNumber,let y=found["surface"] as? NSNumber,b.doubleValue-a.doubleValue>Double(h)*0.04 else{adjusting=true;return}
        top=a.doubleValue/Double(h);base=b.doubleValue/Double(h);surface=min(base,max(top,y.doubleValue/Double(h)))
        detectedBounds = top...base
        if let profile=found["profile"] as? [Int], let aspect=found["aspect"] as? NSNumber {
            hint=ScanHint(profile:profile,aspect:aspect.doubleValue,surface:(surface-top)/(base-top))
        }
    }
}

