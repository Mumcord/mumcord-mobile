// SPDX-License-Identifier: AGPL-3.0-only

// The cases of the desktop's `ui/src/features/chat/typedText.test.ts`, in its order.

use super::*;
use crate::chat::types::ReplyQuote;

const IMG: &str = "<img src=\"data:image/png;base64,iVBORw0KGgo=\">";

/// What the engine stores for typed text.
fn stored(typed: &str) -> String {
    wire::typed_to_html(typed, true)
}

fn editable(body: &str, allow_html: bool) -> EditableParts {
    match edit_source(body, allow_html) {
        EditSource::Editable(parts) => parts,
        other => panic!("not editable: {other:?}"),
    }
}

#[test]
fn loads_typed_text_back_into_the_field_without_loss() {
    for typed in [
        "Evening! Did anyone look into the crahs from last night yet?",
        "two\nlines",
        "first paragraph\n\nsecond paragraph",
        "**bold**, *italic*, ~~gone~~ and `code`",
        "***both***",
        "a link https://example.org/path?a=1&b=2 in text",
        "[the docs](https://example.org/docs)",
        "mail me: someone@example.org",
        "@Priya and #Lobby and an emoji 🎉",
        "quotes \"double\" and 'single' & an ampersand",
        "raw <b>html</b> is text",
        "a ``code with ` one`` tick",
        "```\nplain code\n  indented\n```",
        "```rust\nfn main() {}\n```",
        "before\n\n```js\nlet a = 1;\n```\n\nafter",
        "> quoted line\n> second line\n\nand the answer",
        "- one\n- two\n- three",
        "1. one\n2. two",
        "3. three\n4. four",
        "# Title\n\ntext",
        "above\n\n---\n\nbelow",
        "snake_case_name and 2 * 3 * 4",
        "not \\*italic\\* at all",
        "\\# not a heading",
        "1\\. not a list",
        ">_> stays text",
    ] {
        let html = stored(typed);
        let back = html_to_typed(&html, true).unwrap_or_else(|| panic!("{typed:?} → {html:?}"));
        assert_eq!(stored(&back), html, "{typed:?} came back as {back:?}");
    }
}

#[test]
fn gives_back_what_was_typed_for_everyday_text() {
    for typed in [
        "hello **there**",
        "two\nlines",
        "- one\n- two",
        "see `x` and *y*",
    ] {
        assert_eq!(html_to_typed(&stored(typed), true).as_deref(), Some(typed));
    }
}

#[test]
fn escapes_characters_only_when_they_would_otherwise_turn_into_formatting() {
    assert_eq!(
        html_to_typed("snake_case_name", true).as_deref(),
        Some("snake_case_name")
    );
    assert_eq!(
        html_to_typed("*stars*", true).as_deref(),
        Some("\\*stars\\*")
    );
}

#[test]
fn reads_quotes_and_apostrophes_however_the_stored_text_spells_them() {
    for html in [
        "I'll bring the \"snacks\".",
        "I&#39;ll bring the &quot;snacks&quot;.",
    ] {
        for allow_html in [true, false] {
            assert_eq!(
                html_to_typed(html, allow_html).as_deref(),
                Some("I'll bring the \"snacks\".")
            );
        }
    }
}

#[test]
fn reads_a_message_the_desktop_wrote_with_line_breaks_between_its_blocks() {
    let desktop = "<p>first</p>\n<p>second</p>\n<ul>\n<li>one</li>\n<li>two</li>\n</ul>\n";
    assert_eq!(
        html_to_typed(desktop, true).as_deref(),
        Some("first\n\nsecond\n\n- one\n- two")
    );
    let link = "<a href=\"https://x.test\" rel=\"noopener noreferrer\" target=\"_blank\">site</a>";
    assert_eq!(
        html_to_typed(link, true).as_deref(),
        Some("[site](https://x.test)")
    );
}

#[test]
fn refuses_what_the_field_cannot_express() {
    for html in [
        "<b>bold from another client</b>".to_owned(),
        "<span style=\"color:#ff0000\">red</span>".to_owned(),
        "<u>underlined</u>".to_owned(),
        "<table><tr><td>cell</td></tr></table>".to_owned(),
        "<div data-mumcord-card=\"v=1&amp;title=Hi\"><b>Hi</b></div>".to_owned(),
        format!("text {IMG} text"),
        "<a href=\"https://example.org\" title=\"tip\">link</a>".to_owned(),
        "<ul><li>one<br>more</li></ul>".to_owned(),
        "<font color=\"#00ff00\">green</font>".to_owned(),
        "<p align=\"center\">centred</p><p>text</p>".to_owned(),
    ] {
        assert_eq!(html_to_typed(&html, true), None, "{html}");
    }
}

#[test]
fn reads_text_of_a_plain_text_server_as_it_is() {
    let typed = "a *star* & <tag>\nnext \"line\"";
    let html = wire::typed_to_html(typed, false);
    assert_eq!(html_to_typed(&html, false).as_deref(), Some(typed));
    assert_eq!(html_to_typed("<b>bold</b>", false), None);
}

#[test]
fn loads_plain_text_and_puts_the_new_text_in_its_place() {
    let parts = editable(&stored("the crahs"), true);
    assert_eq!(
        (parts.text.as_str(), parts.quote.as_str()),
        ("the crahs", "")
    );
    assert!(!parts.has_kept_picture());
    assert_eq!(
        parts.body_with(&wire::typed_to_html("the crash", true)),
        "the crash"
    );
}

#[test]
fn keeps_the_quote_of_a_reply_and_loads_only_the_typed_part() {
    let quote = wire::quote_html(
        &ReplyQuote {
            name: "Priya <3".into(),
            snippet: "Anyone \"tried\" it?".into(),
        },
        true,
    );
    let parts = editable(&format!("{quote}{}", stored("**not** yet")), true);
    assert_eq!(
        (parts.text.as_str(), parts.quote.as_str()),
        ("**not** yet", quote.as_str())
    );
    assert_eq!(
        parts.body_with(&wire::typed_to_html("yes", true)),
        format!("{quote}yes")
    );
}

#[test]
fn keeps_the_quote_of_a_reply_on_a_plain_text_server() {
    let quote = wire::quote_html(
        &ReplyQuote {
            name: "Priya".into(),
            snippet: "Anyone?".into(),
        },
        false,
    );
    let parts = editable(&format!("{quote}not yet"), false);
    assert_eq!(
        (parts.text.as_str(), parts.quote.as_str()),
        ("not yet", quote.as_str())
    );
}

#[test]
fn does_not_take_a_typed_quote_block_for_a_reply_quote() {
    let parts = editable(&stored("> a quoted line\n\nand the answer"), true);
    assert_eq!(parts.quote, "");
    assert_eq!(parts.text, "> a quoted line\n\nand the answer");
}

#[test]
fn keeps_pictures_before_and_after_the_text() {
    let body = format!("{IMG}<br>{}<br>{IMG}{IMG}", stored("a *caption*"));
    let parts = editable(&body, true);
    assert_eq!(parts.text, "a *caption*");
    assert_eq!(parts.before, format!("{IMG}<br>"));
    assert_eq!(parts.after, format!("<br>{IMG}{IMG}"));
    assert!(parts.has_kept_picture());
    assert_eq!(
        parts.body_with("new"),
        format!("{IMG}<br>new<br>{IMG}{IMG}")
    );
    // A `>` inside an attribute does not end the picture.
    let odd = "<img alt=\"a > b\" src=\"data:image/png;base64,iVBORw0KGgo=\"> text";
    assert_eq!(editable(odd, true).text, "text");
}

#[test]
fn a_message_of_pictures_only_has_nothing_to_edit() {
    assert_eq!(edit_source(IMG, true), EditSource::Attachment);
    assert_eq!(
        edit_source(&format!("{IMG}<br> {IMG}"), true),
        EditSource::Attachment
    );
}

#[test]
fn a_message_the_field_cannot_express_is_unsupported() {
    assert_eq!(
        edit_source("<u>underlined</u>", true),
        EditSource::Unsupported
    );
    assert_eq!(edit_source("", true), EditSource::Unsupported);
    assert_eq!(
        edit_source(&format!("text {IMG} text"), true),
        EditSource::Unsupported
    );
}
