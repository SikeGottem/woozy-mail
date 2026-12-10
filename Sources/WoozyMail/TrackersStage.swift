// The sample newsletter with two tracking pixels in it, and the still that shows the "Blocked 1 tracker" note.
import Foundation

extension SampleMailService {
    /// The newsletter with a real picture, its one-pixel open tracker, and a second open pixel from a mailing service's host.
    static let sampleNewsletterWithTrackers = sampleNewsletterWithPicture.replacingOccurrences(
        of: "</td></tr></table></body></html>",
        with: #"<img src="https://u1234.ct.sendgrid.net/wf/open?upn=example" alt="" width="40" height="30"></td></tr></table></body></html>"#)
}

/// The newsletter opened with pictures loading (the default) and its trackers taken out, once its page is ready.
@MainActor
func stageTrackersBlocked(_ model: AppModel, _ service: SampleMailService) async {
    let key = "\(SampleMailService.freelance.id)/bulk-1"
    service.setBodyHTML(SampleMailService.sampleNewsletterWithTrackers, threadKey: key, messageID: "bulk-1-1")
    model.open(key)
    for _ in 0..<200 where model.trackersBlocked("bulk-1-1") == 0 { try? await Task.sleep(for: .milliseconds(10)) }
}
