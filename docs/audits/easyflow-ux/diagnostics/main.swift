import Foundation
var n = 0
for size in 1...40 {
 let ids = (0..<size).map { _ in UUID() }
 for i in ids.indices {
  for j in 0...size {
   let out = ReorderLogic.moving(ids, draggedID: ids[i], toInsertionIndex: j) ?? ids
   precondition(out.filter{$0 != ids[i]} == ids.filter{$0 != ids[i]} && out.count == size && out[j > i ? j-1 : j] == ids[i])
   n += 1
  }
 }
}
print("order", n)
var m = PanelStateMachine()
for _ in 0..<100 {
 _ = m.handle(.pointerChanged(.activationEdge))
 _ = m.handle(.pointerChanged(.outside))
 precondition(m.state == .hidden)
 _ = m.handle(.pointerChanged(.activationEdge))
 precondition(m.handle(.activationDwellElapsed) == [.showMain,.focusQuickNote])
 _ = m.handle(.keyboardNavigation)
 _ = m.handle(.pointerChanged(.outside))
 precondition(m.state != .hidden)
 _ = m.handle(.activeSpaceChanged)
 _ = m.handle(.dismissWorkspace)
 precondition(m.state == .hidden)
}
print("cycles",100)
let a = SecondaryPanelContext.task(id:UUID()), b = SecondaryPanelContext.task(id:UUID())
_ = m.handle(.openFromReminder(a))
_ = m.handle(.auxiliaryPresentationChanged(true))
let commands = m.handle(.openFromReminder(b))
print("banner B with settings, commands", commands, "still A",m.state == .secondaryVisible(context:a))
_ = m.handle(.auxiliaryPresentationChanged(false))
let deferred = m.takeDeferredReminder(activeIDs: [b.taskID!])
precondition(deferred == b.taskID)
precondition(m.handle(.openFromReminder(.task(id: deferred!))).contains(.showSecondary(b)))
precondition(m.takeDeferredReminder(activeIDs: [b.taskID!]) == nil)
_ = m.handle(.auxiliaryPresentationChanged(true))
_ = m.handle(.openFromReminder(a))
_ = m.handle(.auxiliaryPresentationChanged(false))
precondition(m.takeDeferredReminder(activeIDs: [b.taskID!]) == nil)
print("deferred click delivered once, stale target ignored")
let now = Date(), base = ReminderCore(title:"A",isCompleted:false)
func resolve(_ x:String,_ y:String,_ done:Bool)->ReminderReconciliationDecision {
 ReminderReconciler.decide(local:.init(title:x,isCompleted:done),baseline:base,external:.init(title:y,isCompleted:false),localChangedAt:now,externalChangedAt:nil)
}
precondition(resolve("A","B",true) == .apply(.init(title:"B",isCompleted:true),pushExternal:true,pullLocal:true))
precondition(resolve("C","B",false) == .conflict)
precondition(resolve("A","A",false) == .noChange(base))
print("sync",3)
