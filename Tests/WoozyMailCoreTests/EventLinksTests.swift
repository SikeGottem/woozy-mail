// Tests which links in an email are offered as event pages: known event sites and links worded as events, never links that act when fetched, and only https.
import Foundation
import Testing
import WoozyMailCore

@Suite struct EventLinksTests {
    @Test func aKnownEventSiteIsOfferedFirst() {
        let body = "See [our site](https://club.example/about). [Book tickets](https://club.example/tickets) or go to https://www.eventbrite.com/e/launch-night-99."
        let found = EventLinks.candidates(in: body)
        #expect(found.map(\.site) == ["eventbrite.com", "club.example"])
        #expect(found.last?.label == "Book tickets")
    }

    @Test func linksThatActWhenFetchedAreNeverOffered() {
        let body = """
        [Unsubscribe from events](https://lu.ma/unsubscribe?u=1) [Confirm your registration](https://lu.ma/confirm/abc)
        [Accept the invite](https://club.example/event/accept?token=1) [RSVP](https://club.example/login?next=event)
        """
        #expect(EventLinks.candidates(in: body).isEmpty)
    }

    @Test func onlyHTTPSAndOnlyOnce() {
        let body = "[Event page](http://club.example/event) [Event page](https://club.example/event) [Register](https://club.example/event)"
        #expect(EventLinks.candidates(in: body).map(\.url.absoluteString) == ["https://club.example/event"])
    }

    @Test func anOrdinaryLinkIsNotAnEvent() {
        #expect(EventLinks.candidates(in: "The photos are in [the Drive folder](https://drive.example/folders/1).").isEmpty)
    }
}
