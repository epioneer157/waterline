import SwiftUI

@main struct WaterlineApp: App {
    @StateObject var store=Store()
    @Environment(\.scenePhase) var phase
    var body: some Scene {
        WindowGroup { Home().environmentObject(store).tint(.teal)
            .task {await store.flush()}
            .onChange(of:phase){ _,p in if p == .active {Task {await store.flush()}} }
            .alert("Waterline",isPresented:Binding(get:{store.message != nil},set:{if !$0 {store.message=nil}})){Button("OK"){store.message=nil}} message:{Text(store.message ?? "")}
        }
    }
}
enum Panel: Identifiable {
    case refill, goal, camera, photo(UIImage), edit(Drink)
    var id:String { switch self {case .refill:"refill";case .goal:"goal";case .camera:"camera";case .photo:"photo";case .edit(let d):d.id.uuidString} }
}
struct Home: View {
    @EnvironmentObject var store:Store
    @State var panel:Panel?
    @State var captured:UIImage?
    @State var manual:Int?
    @State var deleting:Drink?
    @State var date=Date.now
    @State var month=Date.now
    let cal=Calendar.current
    func rows(_ day:Date)->[Drink]{store.data.drinks.filter{cal.isDate($0.date,inSameDayAs:day)}.sorted{$0.date>$1.date}}
    func total(_ day:Date)->Int{rows(day).reduce(0){$0+$1.ounces}}
    var body:some View {
        TabView {
            NavigationStack {TimelineView(.periodic(from:.now,by:60)){ tick in today(tick.date)}.navigationTitle("Waterline")}
              .tabItem{Label("Today",systemImage:"waterbottle")}
            NavigationStack {calendar.navigationTitle("Calendar")}.tabItem{Label("Calendar",systemImage:"calendar")}
            NavigationStack {Form{
                Section("Apple Health"){
                    Toggle("Sync water entries",isOn:Binding(get:{store.data.sync},set:{on in Task{await store.enable(on)}}))
                    Button("Restore drinks from Apple Health"){Task{await store.restore()}}
                    Text("Restore adds available Waterline drinks once. Your bottle level and goal are stored on this iPhone.").font(.footnote)
                }
            }.navigationTitle("Settings")}.tabItem{Label("Settings",systemImage:"gearshape")}
        }
        .sheet(item:$panel,onDismiss:{if let image=captured {captured=nil;panel = .photo(image)}}){ item in
            switch item {
            case .refill: QuantityPicker(title:store.data.setup ? "Refill your bottle?" : "Set up your bottle",detail:"\(store.data.level) fl oz remaining",initial:store.data.capacity,choices:[8,16,24,32,64],save:"Confirm refill"){store.refill($0);manual=nil}
            case .goal: QuantityPicker(title:"Daily goal",detail:"",initial:store.data.goal,choices:[32,48,64,80,96],save:"Save goal"){store.goal($0)}
            case .camera: Camera {image in captured=image;panel=nil}
            case .photo(let image): PhotoReview(image:image)
            case .edit(let d): EditDrink(drink:d)
            }
        }
        .alert("Delete this drink?",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting=nil}}),presenting:deleting){d in
            Button("Delete drink",role:.destructive){store.delete(d.id);manual=nil};Button("Cancel",role:.cancel){}
        } message:{d in Text("\(d.ounces) fl oz · \(d.date.formatted(date:.omitted,time:.shortened))")}
    }
    func today(_ day:Date)->some View {
        List {
            Section {
                HStack {
                    VStack(alignment:.leading,spacing:8){
                        Text("Today’s intake").font(.headline)
                        Text("\(total(day))").font(.system(size:54,weight:.bold,design:.rounded))
                        Text("fl oz")
                        Label("Goal \(store.data.goal) fl oz",systemImage:total(day)>=store.data.goal ? "checkmark":"scope")
                            .labelStyle(GoalLabel(met:total(day)>=store.data.goal))
                    }
                    Spacer()
                    VStack {
                        Bottle(level:manual ?? store.data.level,capacity:store.data.capacity,editing:manual != nil)
                            .frame(width:82,height:140).contentShape(Rectangle())
                            .onTapGesture {if store.data.setup {manual=manual ?? store.data.level}}
                            .overlay {if manual != nil {GeometryReader {g in
                                Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{v in
                                    let fraction=(0.95-v.location.y/g.size.height)/0.72
                                    manual=min(store.data.level,max(0,Int((Double(store.data.capacity)*fraction).rounded())))
                                })
                            }}}
                        Text("\(manual ?? store.data.level) fl oz left").font(.caption)
                        Button(store.data.setup ? "Refill":"Set up"){panel = .refill}.buttonStyle(.borderedProminent).tint(.blue)
                    }
                }.padding(.vertical,8)
            }.listRowBackground(Color.cyan.opacity(0.14))
            if let value=manual {
                Section("Log a drink"){
                    Text("\(store.data.level-value) fl oz drunk")
                    Slider(value:Binding(get:{Double(manual ?? value)},set:{manual=Int($0)}),in:0...Double(max(1,store.data.level)),step:1)
                    Button("Save drink"){store.log(value);manual=nil}.yellowSave().disabled(value>=store.data.level)
                    Button("Cancel"){manual=nil}
                }
            } else {
                Button(store.data.setup ? "Take a bottle photo":"Set up a full bottle"){
                    if !store.data.setup {panel = .refill}
                    else if UIImagePickerController.isSourceTypeAvailable(.camera){panel = .camera}
                    else {store.message="A camera is required. Tap the bottle to log manually."}
                }.yellowSave()
            }
            Section("Today’s drinks"){
                Text("Add a drink by taking a photo or clicking the bottle above.").font(.footnote)
                ForEach(rows(day)){ d in
                    HStack {
                        Label("\(d.ounces) fl oz",systemImage:"waterbottle")
                        Label(d.date.formatted(date:.omitted,time:.shortened),systemImage:"clock").font(.footnote)
                        Spacer()
                        Button("Edit"){panel = .edit(d)}
                        Button{deleting=d} label:{Image(systemName:"xmark")}.accessibilityLabel("Delete drink")
                    }.buttonStyle(.borderless)
                }
            }
        }
    }
    var calendar:some View {List{
        Section("Daily goal"){Button("\(store.data.goal) fl oz"){panel = .goal}}
        Section {
            HStack{Button{move(-1)}label:{Image(systemName:"chevron.left")};Spacer();Text(month.formatted(.dateTime.month(.wide).year()));Spacer();Button{move(1)}label:{Image(systemName:"chevron.right")}}.buttonStyle(.borderless)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:7)){
                let symbols=cal.veryShortStandaloneWeekdaySymbols
                ForEach(0..<7,id:\.self){i in Text(symbols[(i+cal.firstWeekday-1)%7]).font(.caption)}
                let first=cal.date(from:cal.dateComponents([.year,.month],from:month))!
                let offset=(cal.component(.weekday,from:first)-cal.firstWeekday+7)%7
                ForEach(0..<offset,id:\.self){_ in Color.clear.frame(height:1)}
                ForEach(0..<(cal.range(of:.day,in:.month,for:first)?.count ?? 0),id:\.self){i in
                    let d=cal.date(byAdding:.day,value:i,to:first)!
                    Button{date=d}label:{ZStack{Circle().stroke(.teal.opacity(0.15),lineWidth:3)
                        Circle().trim(from:0,to:min(1,CGFloat(total(d))/CGFloat(max(1,store.data.goal)))).stroke(.teal,lineWidth:3).rotationEffect(.degrees(-90))
                        Text("\(i+1)").font(.caption).bold(cal.isDate(d,inSameDayAs:date))
                    }.aspectRatio(1,contentMode:.fit)}.buttonStyle(.plain)
                }
            }
            Text("\(date.formatted(date:.abbreviated,time:.omitted)) · \(total(date)) of \(store.data.goal) fl oz")
        }
    }}
    func move(_ step:Int){month=cal.date(byAdding:.month,value:step,to:month)!;date=month}
}
struct GoalLabel:LabelStyle{
    let met:Bool
    func makeBody(configuration:Configuration)->some View {HStack{configuration.icon.foregroundStyle(met ? Color.yellow:.teal);configuration.title}.font(.caption)}
}
extension View {func yellowSave()->some View {buttonStyle(.borderedProminent).tint(.yellow).foregroundStyle(.black)}}
struct Bottle:View {
    let level:Int,capacity:Int,editing:Bool
    var body:some View {Canvas{ctx,size in
        let w=size.width,h=size.height
        var p=Path();p.move(to:CGPoint(x:w*0.36,y:h*0.12));p.addLine(to:CGPoint(x:w*0.64,y:h*0.12));p.addLine(to:CGPoint(x:w*0.64,y:h*0.20));p.addQuadCurve(to:CGPoint(x:w*0.83,y:h*0.36),control:CGPoint(x:w*0.83,y:h*0.27));p.addLine(to:CGPoint(x:w*0.83,y:h*0.95));p.addLine(to:CGPoint(x:w*0.17,y:h*0.95));p.addLine(to:CGPoint(x:w*0.17,y:h*0.36));p.addQuadCurve(to:CGPoint(x:w*0.36,y:h*0.20),control:CGPoint(x:w*0.17,y:h*0.27));p.closeSubpath()
        let y=h*(0.95-0.72*CGFloat(level)/CGFloat(max(1,capacity)))
        var fill=ctx;fill.clip(to:p);fill.fill(Path(CGRect(x:0,y:y,width:w,height:h-y)),with:.color(.cyan.opacity(0.55)))
        ctx.stroke(p,with:.color(.primary),lineWidth:2)
        ctx.stroke(Path(roundedRect:CGRect(x:w*0.33,y:h*0.03,width:w*0.34,height:h*0.09),cornerRadius:2),with:.color(.primary),lineWidth:2)
        if editing {ctx.fill(Path(CGRect(x:w*0.12,y:y-2,width:w*0.76,height:4)),with:.color(.yellow))}
    }.accessibilityLabel("Bottle, \(level) fluid ounces left")}
}
struct QuantityPicker:View{
    @Environment(\.dismiss) var dismiss
    let title:String,detail:String,initial:Int,choices:[Int],save:String,action:(Int)->Void
    @State var text=""
    @State var picking=false
    @State var custom=false
    var body:some View {NavigationStack{Form{
        if !detail.isEmpty {Text(detail)}
        Button("\(text) fl oz"){picking.toggle()}
        if picking {ForEach(choices,id:\.self){n in Button("\(n) fl oz"){text=String(n);custom=false;picking=false}}
            Button("Other"){custom=true}}
        if custom {TextField("Fluid ounces",text:$text).keyboardType(.numberPad)}
        Button(save){if let n=Int(text){action(n);dismiss()}}.yellowSave().disabled(!(1...1000).contains(Int(text) ?? 0))
        Button("Cancel"){dismiss()}
    }.navigationTitle(title)}.onAppear{text=String(initial)}}
}
struct EditDrink:View{
    @EnvironmentObject var store:Store
    @Environment(\.dismiss) var dismiss
    let drink:Drink
    @State var ounces=""
    @State var time=Date.now
    var body:some View {NavigationStack{Form{TextField("Fluid ounces",text:$ounces).keyboardType(.numberPad)
        DatePicker("Time of day",selection:$time,displayedComponents:.hourAndMinute)
        Button("Save changes"){if let n=Int(ounces){store.edit(drink.id,n,time);dismiss()}}.yellowSave().disabled((Int(ounces) ?? 0)<1)
        Button("Cancel"){dismiss()}
    }.navigationTitle("Edit drink")}.onAppear{ounces=String(drink.ounces);time=drink.date}}
}
