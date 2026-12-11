// Unit tests for PortableMIME extension-to-MIME lookup and PlatformPasswordStore defaults.
import Foundation
import Testing
@testable import WoozyMailIMAP

struct PortableMIMETests {
    @Test func documentsAndOfficeExtensions() {
        #expect(PortableMIME.type(forExtension: "pdf") == "application/pdf")
        #expect(PortableMIME.type(forExtension: "txt") == "text/plain")
        #expect(PortableMIME.type(forExtension: "log") == "text/plain")
        #expect(PortableMIME.type(forExtension: "csv") == "text/csv")
        #expect(PortableMIME.type(forExtension: "tsv") == "text/tab-separated-values")
        #expect(PortableMIME.type(forExtension: "rtf") == "application/rtf")
        #expect(PortableMIME.type(forExtension: "md") == "text/markdown")
        #expect(PortableMIME.type(forExtension: "markdown") == "text/markdown")
        #expect(PortableMIME.type(forExtension: "html") == "text/html")
        #expect(PortableMIME.type(forExtension: "htm") == "text/html")
        #expect(PortableMIME.type(forExtension: "xml") == "application/xml")
        #expect(PortableMIME.type(forExtension: "json") == "application/json")
        #expect(PortableMIME.type(forExtension: "yaml") == "application/yaml")
        #expect(PortableMIME.type(forExtension: "yml") == "application/yaml")
        #expect(PortableMIME.type(forExtension: "vcf") == "text/vcard")
        #expect(PortableMIME.type(forExtension: "eml") == "message/rfc822")
        #expect(PortableMIME.type(forExtension: "epub") == "application/epub+zip")
        #expect(PortableMIME.type(forExtension: "doc") == "application/msword")
        #expect(PortableMIME.type(forExtension: "docx") == "application/vnd.openxmlformats-officedocument.wordprocessingml.document")
        #expect(PortableMIME.type(forExtension: "xls") == "application/vnd.ms-excel")
        #expect(PortableMIME.type(forExtension: "xlsx") == "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
        #expect(PortableMIME.type(forExtension: "ppt") == "application/vnd.ms-powerpoint")
        #expect(PortableMIME.type(forExtension: "pptx") == "application/vnd.openxmlformats-officedocument.presentationml.presentation")
        #expect(PortableMIME.type(forExtension: "odt") == "application/vnd.oasis.opendocument.text")
        #expect(PortableMIME.type(forExtension: "ods") == "application/vnd.oasis.opendocument.spreadsheet")
        #expect(PortableMIME.type(forExtension: "odp") == "application/vnd.oasis.opendocument.presentation")
        #expect(PortableMIME.type(forExtension: "pages") == "application/vnd.apple.pages")
        #expect(PortableMIME.type(forExtension: "numbers") == "application/vnd.apple.numbers")
        #expect(PortableMIME.type(forExtension: "key") == "application/vnd.apple.keynote")
    }

    @Test func calendarExtensions() {
        #expect(PortableMIME.type(forExtension: "ics") == "text/calendar")
        #expect(PortableMIME.type(forExtension: "ical") == "text/calendar")
        #expect(PortableMIME.type(forExtension: "ifb") == "text/calendar")
    }

    @Test func imageExtensions() {
        #expect(PortableMIME.type(forExtension: "png") == "image/png")
        #expect(PortableMIME.type(forExtension: "jpg") == "image/jpeg")
        #expect(PortableMIME.type(forExtension: "jpeg") == "image/jpeg")
        #expect(PortableMIME.type(forExtension: "gif") == "image/gif")
        #expect(PortableMIME.type(forExtension: "webp") == "image/webp")
        #expect(PortableMIME.type(forExtension: "svg") == "image/svg+xml")
        #expect(PortableMIME.type(forExtension: "bmp") == "image/bmp")
        #expect(PortableMIME.type(forExtension: "ico") == "image/vnd.microsoft.icon")
        #expect(PortableMIME.type(forExtension: "tif") == "image/tiff")
        #expect(PortableMIME.type(forExtension: "tiff") == "image/tiff")
        #expect(PortableMIME.type(forExtension: "heic") == "image/heic")
        #expect(PortableMIME.type(forExtension: "heif") == "image/heif")
        #expect(PortableMIME.type(forExtension: "avif") == "image/avif")
    }

    @Test func audioAndVideoExtensions() {
        #expect(PortableMIME.type(forExtension: "mp3") == "audio/mpeg")
        #expect(PortableMIME.type(forExtension: "wav") == "audio/wav")
        #expect(PortableMIME.type(forExtension: "m4a") == "audio/mp4")
        #expect(PortableMIME.type(forExtension: "aac") == "audio/aac")
        #expect(PortableMIME.type(forExtension: "ogg") == "audio/ogg")
        #expect(PortableMIME.type(forExtension: "flac") == "audio/flac")
        #expect(PortableMIME.type(forExtension: "opus") == "audio/opus")
        #expect(PortableMIME.type(forExtension: "aiff") == "audio/aiff")
        #expect(PortableMIME.type(forExtension: "mp4") == "video/mp4")
        #expect(PortableMIME.type(forExtension: "mov") == "video/quicktime")
        #expect(PortableMIME.type(forExtension: "m4v") == "video/x-m4v")
        #expect(PortableMIME.type(forExtension: "webm") == "video/webm")
        #expect(PortableMIME.type(forExtension: "mkv") == "video/x-matroska")
        #expect(PortableMIME.type(forExtension: "avi") == "video/x-msvideo")
        #expect(PortableMIME.type(forExtension: "mpeg") == "video/mpeg")
    }

    @Test func archiveAndCodeExtensions() {
        #expect(PortableMIME.type(forExtension: "zip") == "application/zip")
        #expect(PortableMIME.type(forExtension: "gz") == "application/gzip")
        #expect(PortableMIME.type(forExtension: "tgz") == "application/gzip")
        #expect(PortableMIME.type(forExtension: "tar") == "application/x-tar")
        #expect(PortableMIME.type(forExtension: "7z") == "application/x-7z-compressed")
        #expect(PortableMIME.type(forExtension: "rar") == "application/vnd.rar")
        #expect(PortableMIME.type(forExtension: "bz2") == "application/x-bzip2")
        #expect(PortableMIME.type(forExtension: "xz") == "application/x-xz")
        #expect(PortableMIME.type(forExtension: "zst") == "application/zstd")

        #expect(PortableMIME.type(forExtension: "css") == "text/css")
        #expect(PortableMIME.type(forExtension: "js") == "text/javascript")
        #expect(PortableMIME.type(forExtension: "mjs") == "text/javascript")
        #expect(PortableMIME.type(forExtension: "ts") == "text/typescript")
        #expect(PortableMIME.type(forExtension: "swift") == "text/x-swift")
        #expect(PortableMIME.type(forExtension: "py") == "text/x-python")
        #expect(PortableMIME.type(forExtension: "rs") == "text/x-rust")
        #expect(PortableMIME.type(forExtension: "go") == "text/x-go")
        #expect(PortableMIME.type(forExtension: "c") == "text/x-c")
        #expect(PortableMIME.type(forExtension: "cpp") == "text/x-c++")
        #expect(PortableMIME.type(forExtension: "sh") == "application/x-sh")
        #expect(PortableMIME.type(forExtension: "sql") == "application/sql")
        #expect(PortableMIME.type(forExtension: "wasm") == "application/wasm")
        #expect(PortableMIME.type(forExtension: "woff2") == "font/woff2")
        #expect(PortableMIME.type(forExtension: "ttf") == "font/ttf")
    }

    @Test func normalisesCaseDotsWhitespaceAndFallsBackSafely() {
        #expect(PortableMIME.type(forExtension: "PDF") == "application/pdf")
        #expect(PortableMIME.type(forExtension: "JpEg") == "image/jpeg")
        #expect(PortableMIME.type(forExtension: ".ICS") == "text/calendar")
        #expect(PortableMIME.type(forExtension: "  ..png \n") == "image/png")

        #expect(PortableMIME.type(forExtension: "") == "application/octet-stream")
        #expect(PortableMIME.type(forExtension: "   ") == "application/octet-stream")
        #expect(PortableMIME.type(forExtension: ".") == "application/octet-stream")
        #expect(PortableMIME.type(forExtension: "unknownext") == "application/octet-stream")
        #expect(PortableMIME.type(forExtension: "bin") == "application/octet-stream")
        #expect(PortableMIME.type(forExtension: "pdf\r\nBcc: evil@example.com") == "application/octet-stream")
    }

    @Test func everyReturnedTypeIsHeaderSafe() {
        let samples = ["pdf", "txt", "ics", "docx", "png", "svg", "mp3", "mp4", "zip", "7z", "swift", "woff2", "", "unknown"]
        for ext in samples {
            let mime = PortableMIME.type(forExtension: ext)
            #expect(OutgoingMessage.safeMIME(mime) == mime, "MIME type \(mime) for .\(ext) failed safeMIME")
        }
    }

    @Test func platformPasswordStoreUsesDefaultServiceName() {
        #expect(PlatformPasswordStore.defaultService == "Woozy Mail IMAP")
        #expect(PlatformPasswordStore().service == "Woozy Mail IMAP")
    }
}
