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
    func makeBody(configuration:Configuration)->some View {
        configuration.label.font(.system(size:16,weight:.semibold))
            .padding(.horizontal,compact ? 12 : 14).frame(maxWidth:compact ? nil : .infinity)
            .padding(.vertical,compact ? 10 : 14).foregroundStyle(foreground)
            .background(background,in:RoundedRectangle(cornerRadius:12)).opacity(configuration.isPressed ? 0.7 : 1)
    }
}
extension View {
    func yellowSave()->some View {buttonStyle(ActionStyle(background:gold,foreground:darkInk))}
    func panelCard()->some View {padding(21).frame(maxWidth:.infinity,alignment:.leading).background(card,in:RoundedRectangle(cornerRadius:20))}
    func panelTitle()->some View {font(.system(size:20,weight:.bold))}
}
@main struct WaterlineApp: App {
    @StateObject var store=Store()
    @Environment(\.scenePhase) var phase
    var body: some Scene {
        WindowGroup { if CommandLine.arguments.contains("reference") {ReferenceHost(screen:CommandLine.arguments.last ?? "today").ignoresSafeArea(.container,edges:.bottom)} else {Home().environmentObject(store).tint(.teal)
            .task {await store.flush()}
            .onChange(of:phase){ _,p in if p == .active {Task {await store.flush()}} }
            .alert("Waterline",isPresented:Binding(get:{store.message != nil},set:{if !$0 {store.message=nil}})){Button("OK"){store.message=nil}} message:{Text(store.message ?? "")}
        }
    }}
}
enum Panel: Identifiable {
    case refill, edit(Drink)
    var id:String { switch self {case .refill:"refill";case .edit(let d):d.id.uuidString} }
}
struct Home: View {
    @EnvironmentObject var store:Store
    @State var panel:Panel?
    @State private var showCamera=false
    @State private var reminderTask:Task<Void,Never>?
    @State var captured:UIImage?
    @State var manual:Int?
    @State var deleting:Drink?
    @State var date=Date.now
    @State var month=Date.now
    let cal=Calendar.current
    func rows(_ day:Date)->[Drink]{store.data.drinks.filter{cal.isDate($0.date,inSameDayAs:day)}.sorted{$0.date>$1.date}}
    func total(_ day:Date)->Int{rows(day).reduce(0){$0+$1.ounces}}
    @State private var tab=["today","calendar","settings"].firstIndex(of:CommandLine.arguments.last ?? "") ?? 0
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
                    switch tab {
                    case 1: calendar
                    case 2: settings
                    default: TimelineView(.periodic(from:.now,by:60)){ tick in today(tick.date) }
                    }
                }.padding(.horizontal,18).padding(.top,28).padding(.bottom,30).frame(maxWidth:500).frame(maxWidth:.infinity)
            }.scrollDismissesKeyboard(.interactively)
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
        }.background(page).foregroundStyle(ink).tint(teal)
        .sheet(isPresented:$showCamera){Camera{image in captured=image;showCamera=false}}
        .overlay {
            if panel != nil || deleting != nil {
                ZStack {
                    Color.black.opacity(0.45).ignoresSafeArea()
                    ViewThatFits(in:.vertical){dialog; ScrollView{dialog}}
                        .padding(.horizontal,18).frame(maxWidth:396)
                }
            }
        }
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
            case .refill: QuantityPicker(title:"Refill your bottle?",detail:"\(store.data.level) fl oz remaining",initial:store.data.capacity,choices:[8,16,24,32,64],save:"Confirm refill",action:{store.refill($0);manual=nil},close:{self.panel=nil})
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
                        Bottle(level:manual ?? store.data.level,capacity:store.data.capacity,editing:manual != nil)
                            .frame(width:96,height:159).contentShape(Rectangle()).onTapGesture{manual=manual ?? store.data.level}
                            .overlay {if manual != nil {GeometryReader{g in Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{v in
                                manual=min(store.data.level,max(0,Int((Double(store.data.capacity)*(102-106*v.location.y/g.size.height)/65).rounded())))
                            })}}}
                        Text("\(manual ?? store.data.level) fl oz left").font(.system(size:13))
                        Button("Refill"){panel = .refill}.buttonStyle(ActionStyle(background:Color(red:0.09,green:0.42,blue:0.65),foreground:.white))
                    }.frame(width:112)
                }
            }.padding(.horizontal,24).padding(.top,25).padding(.bottom,44)
            .background(alignment:.bottom){GeometryReader{g in Ellipse().fill(palette(0x75dddf,0x226269)).frame(width:g.size.width*1.2,height:70).rotationEffect(.degrees(-4)).position(x:g.size.width/2,y:g.size.height+7)}}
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
                    Text("\(store.data.level-value) fl oz drunk")
                    Button("Save drink"){store.log(value);manual=nil}.yellowSave().disabled(value>=store.data.level).opacity(value>=store.data.level ? 0.55 : 1)
                    Button("Cancel"){manual=nil}.buttonStyle(ActionStyle())
                }.panelCard()
            } else if let image=captured {
                PhotoReview(image:image){captured=nil}
            } else {
                Button("Take a bottle photo"){if UIImagePickerController.isSourceTypeAvailable(.camera){showCamera=true}else{store.message="Tap the bottle to log manually when the camera is unavailable."}}.yellowSave().panelCard()
            }
            VStack(alignment:.leading,spacing:12){
                Text("Today’s drinks").panelTitle()
                Text("Add a drink by taking a photo or clicking the bottle above.").foregroundStyle(muted)
                if rows(day).isEmpty{Text("Your first drink will appear here.").foregroundStyle(muted)}
                ForEach(rows(day)){d in
                    HStack(spacing:8){
                        ViewThatFits(in:.horizontal){HStack{amount(d);clock(d)};VStack(alignment:.leading){amount(d);clock(d)}}
                        Spacer(minLength:0)
                        Button("Edit"){panel = .edit(d)};Button("×"){deleting=d}.accessibilityLabel("Delete drink")
                    }.buttonStyle(ActionStyle(compact:true))
                    Divider()
                }
            }.panelCard()
        }
    }
    func amount(_ d:Drink)->some View {HStack(spacing:4){Image("wl-drink").resizable().scaledToFit().frame(width:20,height:24).foregroundStyle(teal);Text("\(d.ounces) fl oz")}}
    func clock(_ d:Drink)->some View {HStack(spacing:4){Image("wl-clock").resizable().scaledToFit().frame(width:20,height:20).foregroundStyle(teal);Text(d.date.formatted(date:.omitted,time:.shortened))}}
    var settings:some View {VStack(alignment:.leading,spacing:16){
        VStack(alignment:.leading,spacing:12){Text("Settings").panelTitle()
            Toggle("Sync to Apple Health",isOn:Binding(get:{store.data.sync},set:{on in Task{await store.enable(on)}}))
            Text("Save confirmed drinks to Apple Health on this iPhone.").foregroundStyle(muted)
            Button("Restore drinks from Apple Health"){Task{await store.restore()}}.buttonStyle(ActionStyle())
        }.panelCard()
        ReminderCard(store:store)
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
            HStack{Button("‹"){move(-1)};Spacer();Text(month.formatted(.dateTime.month(.wide).year())).panelTitle();Spacer();Button("›"){move(1)}}.buttonStyle(ActionStyle(compact:true))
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
                    }.aspectRatio(1,contentMode:.fit).overlay{if cal.isDate(d,inSameDayAs:date){RoundedRectangle(cornerRadius:10).stroke(teal,lineWidth:2)}}}.buttonStyle(.plain)
                }
            }
            Text("\(date.formatted(date:.abbreviated,time:.omitted)) · \(total(date)) of \(store.data.goal) fl oz")
        }.panelCard()
    }}
    func move(_ step:Int){month=cal.date(byAdding:.month,value:step,to:month)!;date=month}
}
struct GoalLabel:LabelStyle{
    let met:Bool
    func makeBody(configuration:Configuration)->some View {HStack{configuration.icon.foregroundStyle(met ? Color.yellow:.teal);configuration.title}.font(.system(size:16))}
}
struct Bottle:View {
    let level:Int,capacity:Int,editing:Bool
    var body:some View {Canvas{ctx,size in
        ctx.scaleBy(x:size.width/64,y:size.height/106)
        var p=Path();p.move(to:CGPoint(x:23,y:18));p.addLine(to:CGPoint(x:23,y:25))
        p.addCurve(to:CGPoint(x:10,y:46),control1:CGPoint(x:23,y:33),control2:CGPoint(x:10,y:34))
        p.addLine(to:CGPoint(x:10,y:95));p.addQuadCurve(to:CGPoint(x:17,y:102),control:CGPoint(x:10,y:102))
        p.addLine(to:CGPoint(x:47,y:102));p.addQuadCurve(to:CGPoint(x:54,y:95),control:CGPoint(x:54,y:102))
        p.addLine(to:CGPoint(x:54,y:46));p.addCurve(to:CGPoint(x:41,y:25),control1:CGPoint(x:54,y:34),control2:CGPoint(x:41,y:33))
        p.addLine(to:CGPoint(x:41,y:18));p.closeSubpath()
        let y=102-65*CGFloat(level)/CGFloat(max(1,capacity))
        var fill=ctx;fill.clip(to:p);fill.fill(Path(CGRect(x:10,y:y,width:44,height:102-y)),with:.color(palette(0x79dce2,0x55aeb5)))
        if level>0 {fill.fill(Path(CGRect(x:10,y:y-1,width:44,height:2)),with:.color(teal))}
        ctx.stroke(p,with:.color(ink),lineWidth:2)
        ctx.stroke(Path(CGRect(x:21,y:6,width:22,height:12)),with:.color(ink),lineWidth:2)
        if editing {ctx.fill(Path(roundedRect:CGRect(x:11,y:y-1.5,width:42,height:3),cornerRadius:1.5),with:.color(gold))}
    }.accessibilityLabel("Bottle, \(level) fluid ounces left")}
}
struct QuantityPicker:View{
    
    let title:String,detail:String,initial:Int,choices:[Int],save:String,action:(Int)->Void
    let close:()->Void
    @State var text=""
    @State var picking=false
    @State var custom=false
    var body:some View {VStack(alignment:.leading,spacing:12){
        Text(title).panelTitle();Text(detail).foregroundStyle(muted);Text("Refill to")
        Button("\(text) fl oz"){picking.toggle()}.buttonStyle(ActionStyle())
        if picking {LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())]){
            ForEach(choices,id:\.self){n in Button("\(n) fl oz"){text=String(n);custom=false;picking=false}}
            Button("Other"){custom=true}
        }.buttonStyle(ActionStyle(background:teal,foreground:card))}
        if custom {TextField("Capacity (fl oz)",text:$text).keyboardType(.numberPad).textFieldStyle(.roundedBorder)}
        Button(save){if let n=Int(text){action(n);close()}}.buttonStyle(ActionStyle(background:teal,foreground:card)).disabled(!(1...1000).contains(Int(text) ?? 0))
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
struct ReminderCard:View {
    @ObservedObject var store:Store
    @State var enabled=UserDefaults.standard.bool(forKey:"reminderEnabled")
    @State var hours=UserDefaults.standard.object(forKey:"reminderHours") as? Int ?? 2
    @State var start=Calendar.current.startOfDay(for:.now).addingTimeInterval(Double(UserDefaults.standard.object(forKey:"reminderMinute") as? Int ?? 540)*60)
    @State var stop=UserDefaults.standard.object(forKey:"reminderStop") as? Bool ?? true
    @State var status=""
    var body:some View {VStack(alignment:.leading,spacing:12){
        Text("Drink reminders").panelTitle()
        Toggle("Enable reminders",isOn:$enabled)
        Text("Start time");DatePicker("Start time",selection:$start,displayedComponents:.hourAndMinute).labelsHidden()
        Stepper("Repeat every (hours): \(hours)",value:$hours,in:1...24)
        Toggle("Stop when I reach my daily goal",isOn:$stop)
        Button("Save reminders"){Task{await save()}}.yellowSave()
        if !status.isEmpty{Text(status).foregroundStyle(muted)}
    }.panelCard()}
    @MainActor func save() async {
        if enabled {
            let allowed=(try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])) ?? false
            guard allowed else{status="Allow Waterline notifications in iPhone Settings.";return}
        }
        let defaults=UserDefaults.standard, c=Calendar.current
        defaults.set(enabled,forKey:"reminderEnabled");defaults.set(hours,forKey:"reminderHours")
        defaults.set(c.component(.hour,from:start)*60+c.component(.minute,from:start),forKey:"reminderMinute")
        defaults.set(stop,forKey:"reminderStop")
        await scheduleReminders(store.data);status=enabled ? "Reminders saved." : "Reminders turned off."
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
    for minute in stride(from:start,to:1440,by:step){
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
