import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct GroupInfoModelTests {
    @Test func anAdminRenamesAddsGivesRolesRemovesAndSetsThePhoto() async throws {
        let rig = try await Rig(.sample)
        let night = try #require(rig.fake.burrow.friends.directory.myGroups.first).id
        let info = rig.info(night)
        #expect(info.members.dropFirst().map(\.name) == [.friend("Mira"), .friend("Tom"), .known("Sol")])
        #expect(info.members.first?.isMe == true && info.members.first?.role == .admin)
        #expect(info.members.last?.role == .reader)
        #expect(info.permissions.canEdit && info.permissions.canAdd)
        #expect(!info.permissions.canManage(try #require(info.members.first)))
        #expect(info.members.dropFirst().allSatisfy(info.permissions.canManage))
        #expect(info.candidates.map(\.displayName) == ["Juno"])

        #expect(await info.add(Set(info.candidates.map(\.id))))
        #expect(info.candidates.isEmpty)
        let juno = try #require(info.members.first { $0.name == .friend("Juno") })
        #expect(juno.role == GroupPermissions.newMemberRole)
        await info.setRole(.inviter, of: juno.person)
        #expect(info.members.first { $0.person == juno.person }?.role == .inviter)
        #expect(info.members.dropFirst().first?.person == juno.person)
        await info.remove(juno.person)
        #expect(!info.members.contains { $0.person == juno.person })

        #expect(await info.rename(to: "   ") == false)
        #expect(await info.rename(to: " Saturday Game Night "))
        #expect(info.group?.name == "Saturday Game Night")

        #expect(await info.photo(from: Data()) == nil)
        let photo = try #require(await info.photo(from: Data("a square photo".utf8)))
        await info.setPhoto(photo)
        #expect(info.group?.avatar != nil)
        await info.removePhoto()
        #expect(info.group?.avatar == nil)

        #expect(info.isOnlyAdmin)
        #expect(info.friends.failure == nil)
    }

    @Test func aMemberWhoCanAddPeopleAddsFriendsAndChangesNothingElse() async throws {
        var scenario = BurrowFake.FakeScenario.sample
        scenario.groups[0].myRole = .inviter
        scenario.groups[0].members[0].role = .inviter
        scenario.groups[0].members[1].role = .admin
        let rig = try await Rig(scenario)
        let info = rig.info(scenario.groups[0].id)
        #expect(info.permissions.canAdd && !info.permissions.canEdit)
        #expect(!info.members.contains(where: info.permissions.canManage))
        #expect(!info.isOnlyAdmin)
        #expect(await info.add(Set(info.candidates.map(\.id))))
        #expect(info.members.contains { $0.name == .friend("Juno") && $0.role == .member })
        #expect(await info.rename(to: "Ours") == false)
        #expect(info.friends.failure != nil)
    }

    @Test func whatEachRoleMayDo() {
        for role in [GroupRole.reader, .member] {
            let permissions = GroupPermissions(myRole: role, memberCount: 3)
            #expect(!permissions.canAdd && !permissions.canEdit)
        }
        #expect(!GroupPermissions(myRole: nil, memberCount: 3).canAdd)
        #expect(!GroupPermissions(myRole: .admin, memberCount: Limits.groupMembers).canAdd)
        #expect(GroupPermissions(myRole: .admin, memberCount: Limits.groupMembers - 1).canAdd)
    }

    @Test func aGroupThePlayerLeftHasNoPage() async throws {
        let rig = try await Rig(.sample)
        let night = try #require(rig.fake.burrow.friends.directory.myGroups.first).id
        let info = rig.info(night)
        #expect(await info.friends.leave(night))
        #expect(info.group == nil)
        #expect(info.members.isEmpty)
        #expect(!info.permissions.canAdd)
    }

    private struct Rig {
        let fake: FakeBurrow
        let friends: FriendsModel
        let pictures: Pictures

        init(_ scenario: BurrowFake.FakeScenario) async throws {
            fake = FakeBurrow(scenario)
            let app = AppModel(services: TestWorld.services(on: try await PotooFakes.FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
            friends = app.friends(on: fake.burrow)
            let photos = FakePlayerPhotos()
            fake.fileRoots[AppFolder.pictures.rawValue] = photos.folder
            pictures = Pictures(photos: photos)
            pictures.burrow = fake.burrow
        }

        func info(_ group: BurrowCore.GroupID) -> GroupInfoModel {
            GroupInfoModel(id: group, friends: friends, pictures: pictures)
        }
    }
}
