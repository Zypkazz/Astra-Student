import Foundation
@main
struct Check {
    static func main() {
        let a = TransitStopPoint(lat: 50.5, lon: 30.1)
        let b = TransitStopPoint(lat: 50.5, lon: 30.2)
        let c = TransitStopPoint(lat: 50.5, lon: 30.3)
        let direct = TransitPattern(id: "d", number: "1", stops: [a,b,c], boarding: [true,true,true], alighting: [true,true,true])
        let reverse = TransitPattern(id: "r", number: "2", stops: [c,b,a], boarding: [true,true,true], alighting: [true,true,true])
        let first = TransitPattern(id: "f", number: "3", stops: [a,b], boarding: [true,true], alighting: [true,true])
        let second = TransitPattern(id: "s", number: "4", stops: [b,c], boarding: [true,true], alighting: [true,true])
        precondition(TransitPlanner.plans([reverse], from: a, to: c).isEmpty)
        precondition(TransitPlanner.plans([direct], from: a, to: c).first?.stops == 2)
        let transfers = TransitPlanner.plans([first,second], from: a, to: c)
        precondition(transfers.first?.legs.count == 2)
        precondition(TransitPlanner.interval("00:05") == "5 хв")
        precondition(TransitPlanner.interval("15") == "15 хв")
        precondition(TransitPlanner.interval("unknown") == nil)
        print("Transit planner fixtures passed")
    }
}
