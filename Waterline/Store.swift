import Foundation
import HealthKit
import SwiftUI

struct Drink: Identifiable, Codable {
    var id = UUID()
    var date: Date
    var ounces: Int
    var fill: UUID?
    var version = 1
    var uploaded = 0
}
struct ScanHint: Codable {
    var profile: [Int]
    var aspect: Double
    var surface: Double
}
struct Journal: Codable {
    var capacity = 32, level = 32, goal = 64
    var fill = UUID()
    var drinks: [Drink] = []
    var sync = false
    var removed: Set<UUID> = []
    // Older journals recorded all local deletions in removed, regardless of sync.
    // Only explicit deletions made with sync enabled may reach Health.
    var pendingHealthDeletes: Set<UUID>?
    mutating func recordDeletion(_ id: UUID) {
        removed.insert(id)
        if sync {
            var pending = pendingHealthDeletes ?? []
            pending.insert(id)
            pendingHealthDeletes = pending
        }
    }
    var freeDrinkUsed:Bool?
    var setup = false
    var scanHint: ScanHint?

    var consumedThisFill: Int {
        drinks.lazy.filter { $0.fill == self.fill }.reduce(0) { $0 + $1.ounces }
    }
    mutating func reconcileLevel() {
        let expected = max(0, capacity - consumedThisFill)
        if level != expected { level = expected; scanHint = nil }
    }
    mutating func setCapacity(_ ounces: Int, newFill: Bool) {
        if newFill { fill = UUID() }
        capacity = ounces
        scanHint = nil
        setup = true
        reconcileLevel()
    }
}
@MainActor final class Store: ObservableObject {
    @Published private(set) var data = Journal()
    @Published var message: String?
    @Published private(set) var healthStatus:String?
    let membership = Membership()
    @Published var offerRequested=false
    var canStartDrink:Bool { membership.active || data.freeDrinkUsed != true }
    func beginDrink()->Bool {
        if !canStartDrink {offerRequested=true;return false}
        return true
    }
    private let health = HKHealthStore()
    private let water = HKQuantityType(.dietaryWater)
    private let unit = HKUnit.fluidOunceUS()
    private let file: URL
    private var working = false
    private var readable = true
    init() {
        file = URL.applicationSupportDirectory.appending(path: "Waterline", directoryHint: .isDirectory).appending(path: "journal.json")
        if FileManager.default.fileExists(atPath:file.path) {
            do { data = try JSONDecoder().decode(Journal.self, from: Data(contentsOf:file)); data.reconcileLevel() }
            catch { readable = false; message = "Your journal could not be opened. Your saved file has been preserved." }
        }
    }
    @discardableResult private func commit(_ change: (inout Journal)->Void) -> Bool {
        guard readable else { return false }
        var draft = data
        change(&draft)
        draft.reconcileLevel()
        do {
            var directory = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at:directory, withIntermediateDirectories:true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try directory.setResourceValues(flags)
            try JSONEncoder().encode(draft).write(to:file,options:[.atomic,.completeFileProtection])
            data = draft
            return true
        } catch { message = "Could not save on this iPhone: " + error.localizedDescription; return false }
    }
    func checkLevel() {
        if data.level != max(0, data.capacity - data.consumedThisFill) { commit { _ in } }
    }
    func refill(_ ounces:Int) { commit { $0.setCapacity(ounces, newFill: true) } }
    func correctCapacity(_ ounces:Int) {
        guard ounces >= data.consumedThisFill else {
            message = "This fill already has \(data.consumedThisFill) fl oz logged. Check the drinks or start a new refill."
            return
        }
        commit { $0.setCapacity(ounces, newFill: false) }
    }
    func goal(_ ounces:Int){ commit { $0.goal=ounces } }
    @discardableResult func log(_ remaining:Int, scanHint:ScanHint? = nil)->Bool {
        guard remaining >= 0, remaining < data.level else {return false}
        guard beginDrink() else{return false}
        guard commit({ $0.freeDrinkUsed=true; $0.drinks.append(Drink(date:.now,ounces:$0.level-remaining,fill:$0.fill)); $0.level=remaining; $0.scanHint=scanHint }) else {return false}
        Task { await flush() }
        return true
    }
    func edit(_ id:UUID,_ ounces:Int,_ date:Date){
        guard let i=data.drinks.firstIndex(where:{$0.id==id}) else{return}
        let difference=ounces-data.drinks[i].ounces
        if data.drinks[i].fill==data.fill && difference>data.level {message="This amount exceeds the water available in this fill.";return}
        commit { if $0.drinks[i].fill==$0.fill { $0.scanHint=nil;$0.level=min($0.capacity,$0.level-difference)}
            $0.drinks[i].ounces=ounces; $0.drinks[i].date=date; $0.drinks[i].version += 1 }
        Task { await flush() }
    }
    func delete(_ id:UUID){
        guard let drink=data.drinks.first(where:{$0.id==id}) else{return}
        commit { if drink.fill==$0.fill { $0.scanHint=nil;$0.level=min($0.capacity,$0.level+drink.ounces)}
            $0.drinks.removeAll{$0.id==id}; $0.recordDeletion(id) }
        Task { await flush() }
    }
    func enable(_ on:Bool) async {
        if !on {healthStatus=nil;commit { $0.sync=false };return}
        do {
            guard HKHealthStore.isHealthDataAvailable() else {message="Apple Health is unavailable.";return}
            try await health.requestAuthorization(toShare:[water],read:[])
            guard health.authorizationStatus(for:water) == .sharingAuthorized else {message="Allow Waterline to write Water in Health settings.";return}
            commit {$0.sync=true}; await flush()
        } catch {message=error.localizedDescription}
    }
    func flush() async {
        guard data.sync, !working else{return}
        guard health.authorizationStatus(for:water) == .sharingAuthorized else {healthStatus="Sync paused. Allow Waterline to write Water in Apple Health.";return}
        healthStatus=nil
        working=true; defer {working=false}
        do {
            while data.sync {
                if let id=data.pendingHealthDeletes?.first {
                    let predicate=HKQuery.predicateForObjects(withMetadataKey:HKMetadataKeySyncIdentifier,allowedValues:[id.uuidString])
                    _ = try await health.deleteObjects(of:water,predicate:predicate)
                    guard commit({$0.pendingHealthDeletes?.remove(id)}) else{return}
                } else if let d=data.drinks.first(where:{$0.uploaded<$0.version}) {
                    let sample=HKQuantitySample(type:water,quantity:HKQuantity(unit:unit,doubleValue:Double(d.ounces)),start:d.date,end:d.date,metadata:[HKMetadataKeySyncIdentifier:d.id.uuidString,HKMetadataKeySyncVersion:d.version,HKMetadataKeyWasUserEntered:true])
                    try await health.save(sample)
                    guard commit({ journal in
                        if let i=journal.drinks.firstIndex(where:{$0.id==d.id}) {journal.drinks[i].uploaded=d.version}
                    }) else{return}
                } else {return}
            }
        } catch {healthStatus="Drinks are saved on this iPhone. Health sync will retry. "+error.localizedDescription}
    }
    func restore() async {
        do {
            try await health.requestAuthorization(toShare:[],read:[water])
            let predicate=HKQuery.predicateForObjects(from:HKSource.default())
            let query=HKSampleQueryDescriptor(predicates:[.quantitySample(type:water,predicate:predicate)],sortDescriptors:[])
            let samples=try await query.result(for:health)
            var seen=Set(data.drinks.map(\.id)).union(data.removed)
            var restored:[Drink]=[]
            for s in samples {
                guard let raw=s.metadata?[HKMetadataKeySyncIdentifier] as? String,let id=UUID(uuidString:raw),seen.insert(id).inserted else {continue}
                let v=s.metadata?[HKMetadataKeySyncVersion] as? Int ?? 1
                restored.append(Drink(id:id,date:s.startDate,ounces:Int(s.quantity.doubleValue(for:unit).rounded()),version:v,uploaded:v))
            }
            if commit({$0.drinks.append(contentsOf:restored)}) {message="Restored \(restored.count) additional drinks from Apple Health."}
        } catch {message=error.localizedDescription}
    }
}
