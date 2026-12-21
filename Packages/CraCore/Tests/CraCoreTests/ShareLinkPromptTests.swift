import CraCore
import Testing

struct ShareLinkPromptTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/357"))
    func asksInArcsWordsBeforeALinkIsCopied() {
        let folder = ShareLinkPrompt.warning(kind: "Folder")
        #expect(folder.title == "Send this Folder to anyone, on any browser.")
        #expect(folder.message == "Anyone with this link can view your Folder. Viewers won’t receive future updates and this permalink cannot be deleted.")
        #expect(folder.actions == [DialogAction("Copy Link to Folder"), .cancel])
        #expect(folder.suppressionTitle == "Never show me this again.")
        #expect(ShareLinkPrompt.warning(kind: "Split View").title == "Send this Split View to anyone, on any browser.")
    }

    @Test func theToastSaysFolderForASplitToo() {
        #expect(ShareLinkPrompt.toast(kind: "Folder") == "Copied Folder URL")
        #expect(ShareLinkPrompt.toast(kind: "Group") == "Copied Group URL")
        #expect(ShareLinkPrompt.toast(kind: "Split View") == "Copied Folder URL")
    }
}
