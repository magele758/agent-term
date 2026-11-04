import Foundation

var failed = 0

func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if ok {
        print("PASS \(name)")
    } else {
        failed += 1
        print("FAIL \(name) \(detail)")
    }
}

@main
struct TabGroupMain {
    static func main() {
        let store = TabGroupStore()
        let first = store.create(name: "  ")
        check("blank name", store.groups.first?.name == "分组", store.groups.first?.name ?? "")
        let member = UUID()
        let second = store.create(name: "分组", member: member)
        check("unique name", store.groups.last?.name == "分组 2")
        check("member joined", store.groupID(of: member) == second)

        let other = UUID()
        store.add(other, to: first)
        store.add(member, to: first)
        check("move drops old group", store.groupID(of: member) == first)
        check("old group lost the member", store.groups.first { $0.id == second }?.members.isEmpty == true)

        check("rename empty", store.rename(first, to: "  ") == false)
        check("rename", store.rename(first, to: "工作") == true)
        check("renamed", store.groups.first { $0.id == first }?.name == "工作")

        store.move(first, to: 1)
        check("moved to end", store.groups.last?.id == first)

        store.remove(member)
        check("removed", store.groupID(of: member) == nil)

        store.delete(second)
        check("deleted", store.groups.contains { $0.id == second } == false)
        store.delete(UUID())
        check("delete unknown keeps the rest", store.groups.contains { $0.id == first })

        exit(failed == 0 ? 0 : 1)
    }
}
