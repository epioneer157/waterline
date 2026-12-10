import SwiftUI
import UserNotifications

private func palette(_ light: Int, _ dark: Int) -> Color {
    Color(uiColor: UIColor { traits in
        let rgb = traits.userInterfaceStyle == .dark ? dark : light
        return UIColor(red: CGFloat(rgb >> 16)/255, green: CGFloat((rgb >> 8) & 255)/255, blue: CGFloat(rgb & 255)/255, alpha: 1)
    })
}
let page = palette(0xeafafa,0x102329), card = palette(0xffffff,0x1a3036)
let ink = palette(0x102f35,0xe6f6f5), muted = palette(0x456268,0xb3cdcf)
let aqua = palette(0xd9f6f5,0x27474c), teal = palette(0x07575c,0xa5e9e7)
let gold = Color(red:1,green:0.8,blue:0.337)
let darkInk = Color(red:0.063,green:0.184,blue:0.208)
struct ActionStyle: ButtonStyle {
    var background:Color = aqua
    var foreground:Color = teal
    var compact = false
    var verticalPadding:CGFloat? = nil
    func makeBody(configuration:Configuration)->some View {
        configuration.label.font(.system(size:16,weight:.semibold))
            .padding(.horizontal,14).frame(maxWidth:compact ? nil : .infinity)
            .padding(.vertical,verticalPadding ?? (compact ? 10 : 14)).frame(minHeight:compact ? 44 : nil).foregroundStyle(foreground)
            .background(background,in:RoundedRectangle(cornerRadius:12)).opacity(configuration.isPressed ? 0.7 : 1)
    }
}
extension View {
    func yellowSave()->some View {buttonStyle(ActionStyle(background:gold,foreground:darkInk))}
    func panelCard()->some View {padding(21).frame(maxWidth:.infinity,alignment:.leading).background(card,in:RoundedRectangle(cornerRadius:20))}
    func panelTitle()->some View {font(.system(size:20,weight:.bold))}
}
final class ReminderPresentation: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application:UIApplication,didFinishLaunchingWithOptions options:[UIApplication.LaunchOptionsKey:Any]?=nil)->Bool {
        UNUserNotificationCenter.current().delegate=self
        return true
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,withCompletionHandler completion:@escaping (UNNotificationPresentationOptions)->Void){
        completion([.banner,.list,.sound])
    }
}
@main struct WaterlineApp: App {
    @UIApplicationDelegateAdaptor(ReminderPresentation.self) private var reminderPresentation
    @StateObject var store=Store()
    @Environment(\.scenePhase) var phase
    var body: some Scene {
        WindowGroup { Home().environmentObject(store).tint(.teal)
            .task {await store.membership.observe()}
            .task {await store.flush()}
            .onChange(of:phase){ _,p in if p == .active {store.checkLevel();Task {await store.flush()}} }
            .alert("Waterline",isPresented:Binding(get:{store.message != nil},set:{if !$0 {store.message=nil}})){Button("OK"){store.message=nil}} message:{Text(store.message ?? "")}
        }
    }
}
enum Panel: Identifiable {
    case refill, edit(Drink)
    var id:String { switch self {case .refill:"refill";case .edit(let d):d.id.uuidString} }
}
struct Home: View {
    @Environment(\.colorScheme) private var colorScheme
    private var statusBarBackground: Color { colorScheme == .dark ? page : .white }
    @EnvironmentObject var store:Store
    @State var panel:Panel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("automaticDetection") private var automatic = true
    @AppStorage("automaticSave") private var autoSave = false
    @AppStorage("bottleReference") private var reference = Data()
    @State private var calibrating = false
    @State private var calibrationKind = "full"
    @AppStorage("scanDiagnostics") private var diagnostics = false
    @State private var recentScan: Drink?
    @State private var showCamera=false
    @State private var celebrateAfterCamera=false
    @State private var celebration:Date?
    @State private var reminderTask:Task<Void,Never>?
    @State var captured:UIImage?
    @State var manual:Int?
    @State var deleting:Drink?
    @State private var tooltipDay:Date?
    @State var date=Date.now
    @State var month=Date.now
    let cal=Calendar.current
    func rows(_ day:Date)->[Drink]{store.data.drinks.filter{cal.isDate($0.date,inSameDayAs:day)}.sorted{$0.date>$1.date}}
    func total(_ day:Date)->Int{rows(day).reduce(0){$0+$1.ounces}}
    @State private var tab=0
    @State private var setupAmount=""
    @State private var goalOptions=false
    @State private var customGoal=false
    @State private var goalText=""
    @FocusState private var entering:Bool
    var body:some View {
        VStack(spacing:0){
            ScrollView {
                VStack(alignment:.leading,spacing:16){
                    HStack(spacing:10){
                        Text("≈").font(.system(size:24,weight:.bold)).frame(width:34,height:34).foregroundStyle(.white).background(Color(red:0,green:0.48,blue:0.52),in:RoundedRectangle(cornerRadius:12))
                        Text("Waterline").font(.system(size:23,weight:.bold)).tracking(-1)
                    }
                    if let drink = recentScan, store.data.drinks.contains(where: { $0.id == drink.id }) {
                        HStack {
                            Text("\(drink.ounces) fl oz added").bold()
                            Spacer()
                            Button("Undo") { store.delete(drink.id); recentScan = nil }
                            Button("Edit") { panel = .edit(drink); recentScan = nil }
                        }.panelCard().task(id: drink.id) {
                            try? await Task.sleep(for: .seconds(8))
                            if !Task.isCancelled { recentScan = nil }
                        }
                    }
                    switch tab {
                    case 1: calendar
                    case 2: settings
                    default: TimelineView(.periodic(from:.now,by:60)){ tick in today(tick.date) }
                    }
                }.padding(.horizontal,18).padding(.top,28).padding(.bottom,30).frame(maxWidth:500).frame(maxWidth:.infinity)
            }.scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge:.top,spacing:0){statusBarBackground.frame(height:1).background(statusBarBackground.ignoresSafeArea(edges:.top))}

            HStack(spacing:0){
                ForEach(0..<3,id:\.self){i in
                    Button{tab=i; entering=false}label:{
                        VStack(spacing:3){Image(["wl-today","wl-calendar","wl-settings"][i]).resizable().scaledToFit().frame(width:23,height:23)
                            Text(["Today","Calendar","Settings"][i]).font(.system(size:14,weight:.semibold))
                        }.padding(.vertical,7).frame(maxWidth:.infinity).foregroundStyle(tab==i ? teal : muted)
                        .background(tab==i ? aqua : .clear,in:RoundedRectangle(cornerRadius:12))
                    }.accessibilityAddTraits(tab==i ? .isSelected : [])
                }
            }.buttonStyle(.plain).padding(.horizontal,12).padding(.vertical,5).background(card).overlay(alignment:.top){Divider()}
        }.font(.system(size:16)).background(page).foregroundStyle(ink).tint(teal)
         .sheet(isPresented:Binding(get:{store.offerRequested && captured == nil && !showCamera},set:{if !$0 {store.offerRequested=false}})){
            MembershipOffer(membership:store.membership)
        }
        .fullScreenCover(isPresented:$showCamera,onDismiss:{captured=nil;if celebrateAfterCamera {celebrateAfterCamera=false;celebration=Date()}}) {
            ZStack {
                Color.black.ignoresSafeArea()
                if let image=captured {
                    ScrollView {
                        PhotoReview(image:image){showCamera=false}
                            .frame(maxWidth:540).frame(maxWidth:.infinity)
                    }
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius:24,topTrailingRadius:24))
                    .background { UnevenRoundedRectangle(topLeadingRadius:24,topTrailingRadius:24).fill(card).ignoresSafeArea(edges:.bottom) }
                    .padding(.top,10)
                    .foregroundStyle(ink).tint(teal)
                    .transition(.move(edge:.bottom)).zIndex(1)
                } else {
                    Camera(calibrating: calibrating, calibrationKind: calibrationKind, saved: { recentScan = $0 }) { image in
                        guard let image else {showCamera=false;return}
                        withAnimation(reduceMotion ? nil : .easeInOut(duration:0.35)){captured=image}
                    }.transition(.identity)
                }
            }.interactiveDismissDisabled()
        }
        .overlay {
            if panel != nil || deleting != nil {
                ZStack {
                    Color.black.opacity(0.45).ignoresSafeArea()
                    ViewThatFits(in:.vertical){dialog; ScrollView{dialog}}
                        .padding(.horizontal,18).frame(maxWidth:396)
                }
            }
        }
        .overlay { if let celebration, !reduceMotion { GoalFireworks(start:celebration).allowsHitTesting(false).accessibilityHidden(true) } }
        .onChange(of:total(.now)){previous,current in
            if previous < store.data.goal && current >= store.data.goal && !reduceMotion {
                if captured != nil {celebrateAfterCamera=true} else {celebration=Date()}
            }
        }
        .task(id:celebration){guard celebration != nil else{return};try? await Task.sleep(for:.seconds(1.6));if !Task.isCancelled {celebration=nil}}
        .onReceive(store.$data){_ in reminderTask?.cancel();reminderTask=Task{await scheduleReminders(store.data)}}
    }
    @ViewBuilder var dialog:some View {
        if let d=deleting {
            VStack(alignment:.leading,spacing:12){Text("Delete this drink?").panelTitle();Text("\(d.ounces) fl oz · \(d.date.formatted(date:.omitted,time:.shortened))")
                Button("Delete drink"){store.delete(d.id);manual=nil;deleting=nil}.buttonStyle(ActionStyle(background:teal,foreground:card))
                Button("Cancel"){deleting=nil}.buttonStyle(ActionStyle())
            }.panelCard()
        }else if let panel {
            switch panel {
            case .refill: QuantityPicker(initial:store.data.capacity, consumed:store.data.consumedThisFill, choices:[8,16,24,32,64], action:{ amount, newFill in
                if newFill { store.refill(amount) } else { store.correctCapacity(amount) }
                manual=nil
                recentScan=nil
            },close:{self.panel=nil})
            case .edit(let d): EditDrink(drink:d,close:{self.panel=nil})
            }
        }
    }
    func today(_ day:Date)->some View {
        VStack(alignment:.leading,spacing:16){
            HStack(spacing:8){
                VStack(alignment:.leading,spacing:6){
                    Text("Today’s intake").panelTitle()
                    HStack(alignment:.lastTextBaseline,spacing:4){Text("\(total(day))").font(.system(size:58,weight:.bold)).tracking(-3);Text("fl oz")}
                    Label(total(day)>=store.data.goal ? "Goal met · \(store.data.goal) fl oz":"Goal \(store.data.goal) fl oz",systemImage:total(day)>=store.data.goal ? "checkmark":"target")
                        .labelStyle(GoalLabel(met:total(day)>=store.data.goal))
                }.frame(maxWidth:.infinity,alignment:.leading)
                if store.data.setup {
                    VStack(spacing:5){
                        Bottle(fraction:CGFloat(manual ?? store.data.level)/CGFloat(max(1,store.data.capacity)),editing:manual != nil)
                            .animation(reduceMotion || manual != nil ? nil : .easeInOut(duration:0.48),value:CGFloat(manual ?? store.data.level)/CGFloat(max(1,store.data.capacity)))
                            .accessibilityLabel("Bottle, \(manual ?? store.data.level) fluid ounces left")
                            .overlay {
                                GeometryReader { bounds in
                                    Color.clear.contentShape(Rectangle())
                                        .gesture(DragGesture(minimumDistance:0).onChanged { touch in
                                            guard store.beginDrink() else{return}
                                            let fraction=(102-106*touch.location.y/bounds.size.height)/65
                                            manual=min(store.data.level,max(0,Int((CGFloat(store.data.capacity)*fraction).rounded())))
                                        })
                                }
                            }
                            .frame(width:96,height:159)
                        Text("\(manual ?? store.data.level) fl oz left").font(.system(size:13))
                        Button("Refill"){panel = .refill}.buttonStyle(ActionStyle(background:Color(red:0.09,green:0.42,blue:0.65),foreground:.white,verticalPadding:10))
                    }.frame(width:112)
                }
            }.padding(.horizontal,24).padding(.top,25).padding(.bottom,44)
            .background(alignment:.bottom){GeometryReader{g in Ellipse().fill(palette(0x75dddf,0x226269)).frame(width:g.size.width*1.2,height:70).rotationEffect(.degrees(-4)).position(x:g.size.width/2,y:g.size.height+6)}}
            .background(palette(0xb1f0ed,0x20494d)).clipShape(RoundedRectangle(cornerRadius:20))
            if !store.data.setup {
                VStack(alignment:.leading,spacing:12){
                    Text("Set up your bottle").panelTitle();Text("Start with a full, clear, straight-sided bottle.").foregroundStyle(muted)
                    Text("Bottle capacity (US fl oz)")
                    TextField("e.g. 32",text:$setupAmount).keyboardType(.numberPad).textFieldStyle(.roundedBorder).focused($entering)
                    Button("Save full bottle"){if let n=Int(setupAmount),(1...1000).contains(n){store.refill(n);entering=false}}.buttonStyle(ActionStyle(background:teal,foreground:card))
                }.panelCard()
            } else if let value=manual {
                VStack(alignment:.leading,spacing:12){
                    Text("Log a drink").panelTitle();Text("Drag the yellow line to the water left in your bottle.").foregroundStyle(muted)
                    Text("\(store.data.level-value) fl oz drunk").font(.title3.bold()).monospacedDigit()
                    Button("Save drink"){store.log(value);manual=nil}.yellowSave().disabled(value>=store.data.level).opacity(value>=store.data.level ? 0.55 : 1)
                    Button("Cancel"){manual=nil}.buttonStyle(ActionStyle())
                }.panelCard()
            } else {
                Button(automatic ? "Scan bottle" : "Take a bottle photo"){calibrating=false;guard store.beginDrink() else{return};if UIImagePickerController.isSourceTypeAvailable(.camera){showCamera=true}else{store.message="Tap the bottle to log manually when the camera is unavailable."}}.yellowSave().panelCard()
            }
            VStack(alignment:.leading,spacing:12){
                Text("Today’s drinks").panelTitle()
                Text("Add a drink by taking a photo or clicking the bottle above.").foregroundStyle(muted).lineSpacing(3).padding(.bottom,8)
                ForEach(rows(day)){d in
                    HStack(spacing:8){
                        ViewThatFits(in:.horizontal){HStack{amount(d);clock(d)};VStack(alignment:.leading){amount(d);clock(d)}}
                        Spacer(minLength:0)
                        Button("Edit"){panel = .edit(d)};Button("×"){deleting=d}.accessibilityLabel("Delete drink")
                    }.buttonStyle(ActionStyle(compact:true)).padding(.vertical,5)
                    Divider()
                }
            }.padding(.bottom,12).panelCard()
        }
    }
    func amount(_ d:Drink)->some View {HStack(spacing:4){Image("wl-drink").resizable().scaledToFit().frame(width:20,height:24).foregroundStyle(teal);Text("\(d.ounces) fl oz")}}
    func clock(_ d:Drink)->some View {HStack(spacing:4){Image("wl-clock").resizable().scaledToFit().frame(width:20,height:20).foregroundStyle(teal);Text(d.date.formatted(date:.omitted,time:.shortened))}}
    var settings:some View {VStack(alignment:.leading,spacing:16){
        VStack(alignment:.leading,spacing:12){Text("Settings").panelTitle()
            Toggle("Automatic bottle detection", isOn: $automatic)
            if automatic {
                Text("Experimental. Use a clear, upright bottle with a visible water surface. Estimates assume a round bottle filled to the shoulder.").foregroundStyle(muted)
                Button(reference.isEmpty ? "Scan full bottle" : "Replace bottle reference") {
                    calibrationKind = "full"
                    calibrating = true
                    showCamera = true
                }.yellowSave().disabled(!store.data.setup || store.data.level != store.data.capacity)
                Text("Set your capacity and refill before scanning a full bottle. Only measurements are stored on this iPhone.").font(.footnote).foregroundStyle(muted)
                Toggle("Scan diagnostics", isOn: $diagnostics)
                if !reference.isEmpty {
                    if let ref = try? JSONDecoder().decode(BottleReference.self, from: reference), ref.capacity == store.data.capacity {
                        Button(ref.emptyEdges == nil ? "Scan empty bottle" : "Replace empty scan") {
                            calibrationKind = "empty"; calibrating = true; showCamera = true
                        }
                        Button(ref.halfReading == nil ? "Scan half-full bottle" : "Replace half-full scan") {
                            calibrationKind = "half"; calibrating = true; showCamera = true
                        }
                        Text("Optional. Scan the same empty bottle, then fill it with exactly half its capacity by volume. These scans won’t log a drink.").font(.footnote).foregroundStyle(muted)
                    }
                    Toggle("Automatically save strong matches", isOn: $autoSave)
                    Text("May log incorrect amounts, including to Apple Health when sync is on. Leave off to review each estimate.").font(.footnote).foregroundStyle(muted)
                    Button("Forget bottle") { reference = Data(); autoSave = false }
                }
            }
            Divider()
            Toggle("Sync to Apple Health",isOn:Binding(get:{store.data.sync},set:{on in Task{await store.enable(on)}}))
            Text(store.healthStatus ?? "Save confirmed drinks to Apple Health on this iPhone.").foregroundStyle(muted).lineSpacing(3).padding(.bottom,12)
        }.toggleStyle(PrototypeCheckbox()).panelCard()
        ReminderCard(store:store)
        Button("Restore drinks from Apple Health"){Task{await store.restore()}}.buttonStyle(ActionStyle()).padding(21).background(.white,in:RoundedRectangle(cornerRadius:20))
    }}
    var calendar:some View {VStack(spacing:16){
        VStack(alignment:.leading,spacing:12){Text("Daily goal").panelTitle()
            Button("\(store.data.goal) fl oz"){goalOptions.toggle()}.buttonStyle(ActionStyle())
            if goalOptions {
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())]){ForEach([32,48,64,80,96],id:\.self){n in Button("\(n) fl oz"){store.goal(n);goalOptions=false;customGoal=false}};Button("Other"){customGoal=true;goalText=""}}.buttonStyle(ActionStyle(background:teal,foreground:card))
                if customGoal {TextField("Custom goal (fl oz)",text:$goalText).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                    Button("Save goal"){if let n=Int(goalText),n>0{store.goal(n);goalOptions=false;customGoal=false}}.yellowSave()}
            }
        }.panelCard()
        VStack(alignment:.leading,spacing:12){
            HStack{Button{move(-1)}label:{Text("‹").frame(width:20)};Spacer();Text(month.formatted(.dateTime.month(.wide).year())).panelTitle();Spacer();Button{move(1)}label:{Text("›").frame(width:20)}}.buttonStyle(ActionStyle(compact:true))
            let first=cal.date(from:cal.dateComponents([.year,.month],from:month))!
            let offset=cal.component(.weekday,from:first)-1
            let count=cal.range(of:.day,in:.month,for:first)?.count ?? 0
            Grid(horizontalSpacing:3,verticalSpacing:3){
                GridRow{
                    ForEach(cal.shortStandaloneWeekdaySymbols,id:\.self){name in
                        Text(name).font(.system(size:13)).frame(maxWidth:.infinity)
                    }
                }
                ForEach(0..<((offset+count+6)/7),id:\.self){week in
                    GridRow{
                        ForEach(0..<7,id:\.self){column in
                            let index=week*7+column-offset
                            if index>=0 && index<count, let d=cal.date(byAdding:.day,value:index,to:first) {
                                Button{date=d;tooltipDay = tooltipDay == d ? nil : d}label:{
                                    ZStack{
                                        Circle().strokeBorder(aqua,lineWidth:4)
                                        Circle().inset(by:2).trim(from:0,to:min(1,CGFloat(total(d))/CGFloat(max(1,store.data.goal)))).stroke(teal,lineWidth:4).rotationEffect(.degrees(-90))
                                        Text("\(index+1)").font(.system(size:14,weight:.semibold))
                                    }.aspectRatio(1,contentMode:.fit).frame(maxWidth:39)
                                    .frame(maxWidth:.infinity,minHeight:44)
                                    .overlay{if cal.isDate(d,inSameDayAs:date){RoundedRectangle(cornerRadius:12).stroke(teal,lineWidth:2)}}
                                }.buttonStyle(.plain)
                                .accessibilityValue("\(total(d)) ounces")
                                .overlay(alignment:.top){
                                    if tooltipDay == d {
                                        Text("\(total(d)) oz").font(.caption.bold()).monospacedDigit()
                                            .padding(.horizontal,9).padding(.vertical,5)
                                            .foregroundStyle(.white).background(darkInk,in:Capsule())
                                            .fixedSize().offset(y:-25).allowsHitTesting(false)
                                    }
                                }
                            }else{Color.clear.frame(height:1)}
                        }
                    }.zIndex(tooltipDay.map{(cal.component(.day,from:$0)-1+offset)/7 == week} == true ? 1 : 0)
                }
            }.onDisappear{tooltipDay=nil}
            Text("\(date.formatted(.dateTime.month(.abbreviated).day())) · \(total(date)) fl oz of \(store.data.goal) fl oz").foregroundStyle(muted).padding(.top,4)
        }.panelCard()
    }}
    func move(_ step:Int){tooltipDay=nil;month=cal.date(byAdding:.month,value:step,to:month)!;date=month}
}
struct GoalLabel:LabelStyle{
    let met:Bool
    func makeBody(configuration:Configuration)->some View {HStack{if met {Image(systemName:"checkmark.circle.fill").font(.system(size:22,weight:.semibold)).symbolRenderingMode(.palette).foregroundStyle(darkInk,gold)} else {configuration.icon.foregroundStyle(teal)};configuration.title}.font(.system(size:16))}
}
struct Bottle:View, Animatable {
    var fraction:CGFloat
    let editing:Bool
    var animatableData:CGFloat {get{fraction} set{fraction=newValue}}
    var body:some View {Canvas{ctx,size in
        ctx.scaleBy(x:size.width/64,y:size.height/106)
        var p=Path();p.move(to:CGPoint(x:23,y:18));p.addLine(to:CGPoint(x:23,y:25))
        p.addCurve(to:CGPoint(x:10,y:46),control1:CGPoint(x:23,y:33),control2:CGPoint(x:10,y:34))
        p.addLine(to:CGPoint(x:10,y:95));p.addQuadCurve(to:CGPoint(x:17,y:102),control:CGPoint(x:10,y:102))
        p.addLine(to:CGPoint(x:47,y:102));p.addQuadCurve(to:CGPoint(x:54,y:95),control:CGPoint(x:54,y:102))
        p.addLine(to:CGPoint(x:54,y:46));p.addCurve(to:CGPoint(x:41,y:25),control1:CGPoint(x:54,y:34),control2:CGPoint(x:41,y:33))
        p.addLine(to:CGPoint(x:41,y:18));p.closeSubpath()
        let y=102-65*fraction
        var fill=ctx;fill.clip(to:p);fill.fill(Path(CGRect(x:10,y:y,width:44,height:102-y)),with:.color(palette(0x79dce2,0x55aeb5)))
        if fraction>0 {fill.fill(Path(CGRect(x:10,y:y-1,width:44,height:2)),with:.color(teal))}
        ctx.stroke(p,with:.color(ink),lineWidth:2)
        ctx.stroke(Path(CGRect(x:21,y:6,width:22,height:12)),with:.color(ink),lineWidth:2)
        if editing {ctx.fill(Path(roundedRect:CGRect(x:11,y:y-1.5,width:42,height:3),cornerRadius:1.5),with:.color(gold))}
    }}
}
struct QuantityPicker:View{
    
    let initial:Int, consumed:Int, choices:[Int], action:(Int,Bool)->Void
    let close:()->Void
    @State var text=""
    @State var picking=false
    @State var custom=false
    var body:some View {VStack(alignment:.leading,spacing:12){
        Text("Bottle capacity").panelTitle()
        Text("\(consumed) fl oz logged since your last refill").foregroundStyle(muted)
        Button("\(text) fl oz"){picking.toggle()}.buttonStyle(ActionStyle())
        if picking {LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())]){
            ForEach(choices,id:\.self){n in Button("\(n) fl oz"){text=String(n);custom=false;picking=false}}
            Button("Other"){custom=true;picking=false}
        }.buttonStyle(ActionStyle(background:teal,foreground:card))}
        if custom {TextField("Capacity (fl oz)",text:$text).keyboardType(.numberPad).textFieldStyle(.roundedBorder)}
        if let n = Int(text), (1...1000).contains(n) {
            if n != initial {
                if n >= consumed {
                    Text("\(n-consumed) of \(n) fl oz will remain.").foregroundStyle(muted)
                    Button("Save bottle size"){action(n,false);close()}.yellowSave()
                } else {
                    Text("Size must cover the \(consumed) fl oz already logged. You can still start a new refill.").foregroundStyle(muted)
                }
            }
            Button("Refill to \(n) fl oz"){action(n,true);close()}.buttonStyle(ActionStyle(background:teal,foreground:card))
        }
        Button("Cancel"){close()}.buttonStyle(ActionStyle())
    }.panelCard().foregroundStyle(ink).onAppear{text=String(initial)}}
}
struct EditDrink:View{
    @EnvironmentObject var store:Store
    
    let drink:Drink
    let close:()->Void
    @State var ounces=""
    @State var time=Date.now
    var body:some View {VStack(alignment:.leading,spacing:12){Text("Edit drink").panelTitle()
        Text("Amount (fl oz)");TextField("Amount",text:$ounces).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
        DatePicker("Time of day",selection:$time,displayedComponents:.hourAndMinute)
        Button("Save changes"){if let n=Int(ounces){store.edit(drink.id,n,time);close()}}.yellowSave().disabled((Int(ounces) ?? 0)<1)
        Button("Cancel"){close()}.buttonStyle(ActionStyle())
    }.panelCard().foregroundStyle(ink).onAppear{ounces=String(drink.ounces);time=drink.date}}
}
struct PrototypeCheckbox:ToggleStyle{
    func makeBody(configuration:Configuration)->some View{
        Button{configuration.isOn.toggle()}label:{
            HStack{configuration.label.fontWeight(.semibold);Spacer()
                RoundedRectangle(cornerRadius:6).fill(configuration.isOn ? teal : card)
                    .overlay{RoundedRectangle(cornerRadius:6).stroke(configuration.isOn ? teal : muted,lineWidth:1)}
                    .overlay{if configuration.isOn{Image(systemName:"checkmark").font(.system(size:15,weight:.bold)).foregroundStyle(card)}}
                    .frame(width:24,height:24)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(configuration.isOn ? "On":"Off")
    }
}
struct ReminderCard:View {
    @ObservedObject var store:Store
    @State var enabled=UserDefaults.standard.bool(forKey:"reminderEnabled")
    @State var hours=String(UserDefaults.standard.object(forKey:"reminderHours") as? Int ?? 2)
    @State var start=Self.time(UserDefaults.standard.object(forKey:"reminderMinute") as? Int ?? 540)
    @State var stop=UserDefaults.standard.object(forKey:"reminderStop") as? Bool ?? true
    @Environment(\.scenePhase) private var phase
    @State private var permission:UNAuthorizationStatus = .notDetermined
    private var allowed:Bool { [.authorized,.provisional,.ephemeral].contains(permission) }
    @MainActor private func refreshPermission() async {
        let settings=await UNUserNotificationCenter.current().notificationSettings()
        permission=settings.authorizationStatus
    }
    @MainActor private func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])
        await refreshPermission()
    }
    @State private var editingTime:String?
    private static func minute(_ date:Date)->Int {
        Calendar.current.component(.hour,from:date)*60+Calendar.current.component(.minute,from:date)
    }
    private static func time(_ minute:Int)->Date {
        Calendar.current.date(bySettingHour:minute/60,minute:minute%60,second:0,of:.now) ?? .now
    }
    @State private var endTime=Self.time(UserDefaults.standard.object(forKey:"reminderEndMinute") as? Int ?? max(1260,UserDefaults.standard.integer(forKey:"reminderMinute")))
    private func reminderTimeField(_ name:String,selection:Binding<Date>)->some View {
        VStack(alignment:.leading,spacing:6){
            Text(name)
            Button {editingTime=name} label:{
                Text(selection.wrappedValue.formatted(date:.omitted,time:.shortened))
                    .padding(.horizontal,10).frame(width:144,height:44,alignment:.leading)
                    .overlay{RoundedRectangle(cornerRadius:10).stroke(muted.opacity(0.65))}
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(name)
            .sheet(isPresented:Binding(get:{editingTime==name},set:{if !$0 && editingTime==name {editingTime=nil}})){
                VStack {
                    DatePicker(name,selection:selection,displayedComponents:.hourAndMinute).datePickerStyle(.wheel)
                    Button("Done"){editingTime=nil}.buttonStyle(ActionStyle())
                }.padding().presentationDetents([.height(300)])
            }
        }
    }
    @State private var saveToastID: UUID?
    @State private var settingsPrompt=false
    @State var status=""
    var body:some View {VStack(alignment:.leading,spacing:12){
        Text("Drink reminders").panelTitle()
        Toggle("Enable reminders",isOn:$enabled).padding(.vertical,4)
            .onChange(of:enabled){_,on in
                status=""
                if !on {
                    UserDefaults.standard.set(false,forKey:"reminderEnabled")
                    Task{await scheduleReminders(store.data)}
                }
            }
        Group {
        reminderTimeField("Start time",selection:$start)
        reminderTimeField("End time",selection:$endTime)
        VStack(alignment:.leading,spacing:6){Text("Repeat every (hours)");TextField("Hours",text:$hours).keyboardType(.numberPad).padding(12).overlay{RoundedRectangle(cornerRadius:10).stroke(muted.opacity(0.65))}}
        Toggle("Stop when I reach my daily goal",isOn:$stop)
        Button("Save reminders"){Task{await save()}}.buttonStyle(ActionStyle(background:enabled ? gold : Color.gray.opacity(0.25),foreground:enabled ? darkInk : muted))
        }.disabled(!enabled).opacity(enabled ? 1 : 0.5)
        .alert("Allow drink reminders?",isPresented:$settingsPrompt){
            Button("iPhone Settings"){if let url=URL(string:UIApplication.openNotificationSettingsURLString){UIApplication.shared.open(url)}}
            Button("Cancel",role:.cancel){}
        } message:{Text("Turn on notifications for Waterline in iPhone Settings.")}
        if !status.isEmpty{Text(status).foregroundStyle(muted)}
    }.toggleStyle(PrototypeCheckbox()).panelCard()
    .overlay(alignment: .bottom) {
        if let id = saveToastID {
            Label("Reminder settings saved", systemImage: "checkmark")
                .font(.subheadline.bold()).padding(.horizontal, 16).padding(.vertical, 10)
                .foregroundStyle(Color.white).background(darkInk, in: Capsule())
                .padding(.bottom, 8).allowsHitTesting(false)
                .task(id: id) {
                    UIAccessibility.post(notification: .announcement, argument: "Reminder settings saved")
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    if saveToastID == id { saveToastID = nil }
                }
        }
    }.onDisappear { saveToastID = nil }.task(id:phase){if phase == .active {await refreshPermission()}}}
    @MainActor func save() async {
        saveToastID = nil
        guard Self.minute(endTime)>=Self.minute(start) else {status="Choose an end time at or after the start time.";return}
        guard let interval=Int(hours),(1...24).contains(interval) else {status="Enter an interval from 1 to 24 hours.";return}
        if enabled {
            await refreshPermission()
            if permission == .notDetermined {await requestPermission()}
            guard allowed else{settingsPrompt=true;return}
        }
        let defaults=UserDefaults.standard, c=Calendar.current
        defaults.set(enabled,forKey:"reminderEnabled");defaults.set(interval,forKey:"reminderHours")
        defaults.set(c.component(.hour,from:start)*60+c.component(.minute,from:start),forKey:"reminderMinute")
        defaults.set(Self.minute(endTime),forKey:"reminderEndMinute")
        defaults.set(stop,forKey:"reminderStop")
        await scheduleReminders(store.data)
        let pending=await UNUserNotificationCenter.current().pendingNotificationRequests()
        let next=pending.filter{$0.identifier.hasPrefix("waterline.")}.compactMap{($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()}.min()
        if let next {saveToastID = UUID();status="Next reminder: " + next.formatted(date:.abbreviated,time:.shortened)}
        else {status="No reminder is scheduled. Save again to retry."}
    }
}
@MainActor func scheduleReminders(_ journal:Journal) async {
    let center=UNUserNotificationCenter.current(),defaults=UserDefaults.standard,c=Calendar.current,now=Date()
    let pending=await center.pendingNotificationRequests()
    guard !Task.isCancelled else{return}
    center.removePendingNotificationRequests(withIdentifiers:pending.map(\.identifier).filter{$0.hasPrefix("waterline.")})
    guard defaults.bool(forKey:"reminderEnabled") else{return}
    let start=defaults.integer(forKey:"reminderMinute"),step=max(1,defaults.integer(forKey:"reminderHours"))*60
    let skipToday=defaults.bool(forKey:"reminderStop") && journal.drinks.filter{c.isDateInToday($0.date)}.reduce(0){$0+$1.ounces}>=journal.goal
    let end=defaults.object(forKey:"reminderEndMinute") as? Int ?? max(start,1260)
    var slots=Array(stride(from:start,through:end,by:step))
    if slots.last != end {slots.append(end)}
    for minute in slots{
        guard !Task.isCancelled else{return}
        let time=DateComponents(hour:minute/60,minute:minute%60)
        let content=UNMutableNotificationContent();content.title="Waterline";content.body="Time for a drink of water.";content.sound = .default
        // A repeating weekly reminder for each weekday would exceed iOS's pending limit
        // at hourly intervals. Suppress today's remaining slots with calendar dates.
        if skipToday && minute>c.component(.hour,from:now)*60+c.component(.minute,from:now) {
            for offset in 1...2 {
                guard let day=c.date(byAdding:.day,value:offset,to:now) else{continue}
                var date=c.dateComponents([.year,.month,.day],from:day);date.hour=time.hour;date.minute=time.minute
                try? await center.add(UNNotificationRequest(identifier:"waterline.\(minute).\(offset)",content:content,trigger:UNCalendarNotificationTrigger(dateMatching:date,repeats:false)))
            }
        }else{
            try? await center.add(UNNotificationRequest(identifier:"waterline.\(minute)",content:content,trigger:UNCalendarNotificationTrigger(dateMatching:time,repeats:true)))
        }
    }
}

private struct GoalFireworks:View {
    let start:Date
    var body:some View {
        TimelineView(.animation){tick in
            Canvas {ctx,size in
                let elapsed=tick.date.timeIntervalSince(start)
                let colors:[Color]=[gold,.teal,.orange,.cyan]
                for burst in 0..<3 {
                    let t=elapsed-Double(burst)*0.18
                    guard t>=0 && t<1.15 else {continue}
                    let cx=size.width*[0.23,0.72,0.49][burst]
                    let cy=size.height*[0.31,0.25,0.44][burst]
                    for spark in 0..<32 {
                        let angle=Double(spark)*2*Double.pi/32+Double(burst)
                        let radius=(1-exp(-3*t))*(Double(size.width)*0.24+Double(spark%3)*15)
                        let x=cx+cos(angle)*radius, y=cy+sin(angle)*radius+30*t*t
                        ctx.fill(Path(ellipseIn:CGRect(x:x,y:y,width:6,height:6)),with:.color(colors[(spark+burst)%4].opacity(1-t/1.15)))
                    }
                }
            }
        }
    }
}
