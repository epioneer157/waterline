import SwiftUI
import UIKit
import JavaScriptCore

struct Camera:UIViewControllerRepresentable {
    var finish:(UIImage?)->Void
    func makeCoordinator()->Coordinator {Coordinator(finish)}
    func makeUIViewController(context:Context)->UIImagePickerController{
        let picker=UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate=context.coordinator
        return picker
    }
    func updateUIViewController(_ ui:UIViewControllerType,context:Context){}
    final class Coordinator:NSObject,UIImagePickerControllerDelegate,UINavigationControllerDelegate{
        let finish:(UIImage?)->Void
        init(_ finish:@escaping (UIImage?)->Void){self.finish=finish}
        func imagePickerControllerDidCancel(_ picker:UIImagePickerController){finish(nil)}
        func imagePickerController(_ picker:UIImagePickerController,didFinishPickingMediaWithInfo info:[UIImagePickerController.InfoKey:Any]){finish(info[.originalImage] as? UIImage)}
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
        }.panelCard().onAppear{estimate()}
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

