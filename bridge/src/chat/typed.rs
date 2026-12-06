// SPDX-License-Identifier: AGPL-3.0-only

//! The typed form of a stored message, for editing it (Mumcord spec 21, FR-21.5 … FR-21.7).
//!
//! `wire::typed_to_html` turns what the user typed into the HTML that is sent. Editing needs the
//! way back: the stored HTML as text for the message field. The way back is only trusted when
//! the way forward gives the stored message again; otherwise the message counts as "cannot be
//! edited" instead of silently changing its formatting.
//!
//! A stored message is more than its typed text: a reply starts with its quote, and pictures
//! sit before or after the text. Those parts are kept as the exact strings they are stored as
//! and are put back around the newly typed text.
//!
//! A port of the desktop app's `ui/src/features/chat/typedText.ts` with its test cases. The
//! desktop compares the HTML as its own sanitiser writes it; the bridge compares the tags,
//! attributes and text of both sides, so a message written on the desktop (whose Markdown
//! library puts line breaks between blocks) can be edited on the phone and the other way round.

use super::content::{self, Node};
use super::wire;

/// A message taken apart for editing: `quote + before + ‹text› + after` is its stored body.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct EditableParts {
    /// The typed form of the text, as it is loaded into the message field.
    pub(crate) text: String,
    /// The reply quote in front, kept as stored (FR-21.7); empty when the message is no reply.
    pub(crate) quote: String,
    /// Pictures before and after the text, kept as stored (FR-21.5).
    pub(crate) before: String,
    pub(crate) after: String,
}

impl EditableParts {
    /// The complete new body: the kept parts around the newly typed text (already HTML).
    pub(crate) fn body_with(&self, typed_html: &str) -> String {
        format!("{}{}{typed_html}{}", self.quote, self.before, self.after)
    }

    /// Whether the message carries a picture that stays when its text is removed (FR-21.8).
    pub(crate) fn has_kept_picture(&self) -> bool {
        !self.before.is_empty() || !self.after.is_empty()
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum EditSource {
    Editable(EditableParts),
    /// Only a picture: there is no text to edit, so Edit is not offered.
    Attachment,
    /// Text the message field cannot express: delete only (FR-21.6).
    Unsupported,
}

/// Something the message field cannot express.
struct Inexpressible;

type Typed = Result<String, Inexpressible>;
type TextOf = fn(&str, bool) -> String;

enum Tree {
    Text(String),
    Element {
        tag: String,
        attributes: Vec<(String, String)>,
        children: Vec<Tree>,
    },
}

/// An element whose end tag has not come yet: its tag, attributes and children so far.
type OpenElement = (String, Vec<(String, String)>, Vec<Tree>);

const VOID_TAGS: [&str; 3] = ["br", "hr", "img"];
const BLOCK_TAGS: [&str; 6] = ["p", "pre", "ul", "ol", "hr", "blockquote"];
const CODE_LANGUAGE_ATTRIBUTE: &str = "data-mumcord-lang";

fn heading_level(tag: &str) -> Option<usize> {
    let level = tag.strip_prefix('h')?.parse().ok()?;
    (1..=6).contains(&level).then_some(level)
}

fn is_block(tag: &str) -> bool {
    BLOCK_TAGS.contains(&tag) || heading_level(tag).is_some()
}

/// The tags of sanitised HTML as a tree; `None` when they do not nest properly.
fn tree(nodes: Vec<Node>) -> Option<Vec<Tree>> {
    let mut open: Vec<OpenElement> = vec![(String::new(), Vec::new(), Vec::new())];
    for node in nodes {
        match node {
            Node::Text(text) => open.last_mut()?.2.push(Tree::Text(text)),
            Node::Open(tag, attributes) if VOID_TAGS.contains(&tag.as_str()) => {
                open.last_mut()?.2.push(Tree::Element {
                    tag,
                    attributes,
                    children: Vec::new(),
                });
            }
            Node::Open(tag, attributes) => open.push((tag, attributes, Vec::new())),
            Node::Close(tag) if VOID_TAGS.contains(&tag.as_str()) => {}
            Node::Close(tag) => {
                let (opened, attributes, children) = open.pop()?;
                if opened != tag {
                    return None;
                }
                open.last_mut()?.2.push(Tree::Element {
                    tag,
                    attributes,
                    children,
                });
            }
        }
    }
    let (_, _, children) = open.pop()?;
    open.is_empty().then_some(children)
}

fn text_content(nodes: &[Tree]) -> String {
    let mut out = String::new();
    for node in nodes {
        match node {
            Tree::Text(text) => out.push_str(text),
            Tree::Element { children, .. } => out.push_str(&text_content(children)),
        }
    }
    out
}

fn attribute<'a>(attributes: &'a [(String, String)], name: &str) -> Option<&'a str> {
    attributes
        .iter()
        .find(|(n, _)| n == name)
        .map(|(_, value)| value.as_str())
}

fn as_typed(text: &str, _line_start: bool) -> String {
    text.to_owned()
}

/// Text with the characters escaped that Markdown would otherwise read as formatting, e.g. a
/// message that really contains `*stars*`.
fn escaped(text: &str, line_start: bool) -> String {
    let mut inline = String::with_capacity(text.len());
    for c in text.chars() {
        if "\\`*_~[]<".contains(c) {
            inline.push('\\');
        }
        inline.push(c);
    }
    if !line_start {
        return inline;
    }
    // What would start a heading, a quote or a list at the beginning of a line.
    let indent = inline.len() - inline.trim_start().len();
    let rest = &inline[indent..];
    let digits = rest.chars().take_while(char::is_ascii_digit).count();
    let at = match rest.chars().nth(digits) {
        Some('#' | '>' | '+' | '-') if digits == 0 => indent,
        Some('.' | ')') if digits > 0 => indent + digits,
        _ => return inline,
    };
    inline.insert(at, '\\');
    inline
}

fn fence(code: &str) -> String {
    let mut ticks = "`".to_owned();
    while code.contains(&ticks) {
        ticks.push('`');
    }
    // A space keeps a backtick at either end apart from the fence.
    let pad = if code.starts_with('`') || code.ends_with('`') {
        " "
    } else {
        ""
    };
    format!("{ticks}{pad}{code}{pad}{ticks}")
}

fn link(attributes: &[(String, String)], children: &[Tree], text_of: TextOf) -> Typed {
    let href = attribute(attributes, "href").ok_or(Inexpressible)?;
    if attribute(attributes, "title").is_some() {
        return Err(Inexpressible);
    }
    let shown = text_content(children);
    let only_text = children.iter().all(|node| matches!(node, Tree::Text(_)));
    // An address typed as it is became a link by itself; it goes back as typed.
    if only_text
        && (href == shown || href == format!("http://{shown}") || href == format!("mailto:{shown}"))
    {
        return Ok(shown);
    }
    if href
        .chars()
        .any(|c| c.is_whitespace() || "()<>".contains(c))
    {
        return Err(Inexpressible);
    }
    Ok(format!("[{}]({href})", inline(children, text_of)?))
}

fn inline(nodes: &[Tree], text_of: TextOf) -> Typed {
    let mut out = String::new();
    for node in nodes {
        match node {
            Tree::Text(text) => {
                let line_start = out.is_empty() || out.ends_with('\n');
                out.push_str(&text_of(text, line_start));
            }
            Tree::Element {
                tag,
                attributes,
                children,
            } => match tag.as_str() {
                "br" => out.push('\n'),
                "strong" => out.push_str(&format!("**{}**", inline(children, text_of)?)),
                "em" => out.push_str(&format!("*{}*", inline(children, text_of)?)),
                "del" => out.push_str(&format!("~~{}~~", inline(children, text_of)?)),
                "code" => out.push_str(&fence(&text_content(children))),
                "a" => out.push_str(&link(attributes, children, text_of)?),
                _ => return Err(Inexpressible),
            },
        }
    }
    Ok(out)
}

fn code_block(attributes: &[(String, String)], children: &[Tree]) -> Typed {
    let [
        Tree::Element {
            tag,
            children: code,
            ..
        },
    ] = children
    else {
        return Err(Inexpressible);
    };
    if tag != "code" {
        return Err(Inexpressible);
    }
    let text = text_content(code);
    let text = text.strip_suffix('\n').unwrap_or(&text);
    let mut ticks = "```".to_owned();
    while text.contains(&ticks) {
        ticks.push('`');
    }
    let language = attribute(attributes, CODE_LANGUAGE_ATTRIBUTE).unwrap_or_default();
    Ok(format!("{ticks}{language}\n{text}\n{ticks}"))
}

fn list(tag: &str, attributes: &[(String, String)], children: &[Tree], text_of: TextOf) -> Typed {
    let mut number: u64 = attribute(attributes, "start")
        .and_then(|start| start.parse().ok())
        .unwrap_or(1);
    let mut lines = Vec::new();
    for item in children {
        match item {
            Tree::Text(text) if text.trim().is_empty() => {}
            Tree::Element { tag, children, .. } if tag == "li" => {
                let text = inline(children, text_of)?;
                // A second line inside an item needs indenting rules this conversion does not try.
                if text.contains('\n') {
                    return Err(Inexpressible);
                }
                lines.push(text);
            }
            _ => return Err(Inexpressible),
        }
    }
    Ok(lines
        .into_iter()
        .map(|text| {
            if tag == "ol" {
                number += 1;
                format!("{}. {text}", number - 1)
            } else {
                format!("- {text}")
            }
        })
        .collect::<Vec<_>>()
        .join("\n"))
}

fn block(node: &Tree, text_of: TextOf) -> Typed {
    let Tree::Element {
        tag,
        attributes,
        children,
    } = node
    else {
        return Err(Inexpressible);
    };
    if let Some(level) = heading_level(tag) {
        return Ok(format!(
            "{} {}",
            "#".repeat(level),
            inline(children, text_of)?
        ));
    }
    match tag.as_str() {
        "p" => inline(children, text_of),
        "pre" => code_block(attributes, children),
        "ul" | "ol" => list(tag, attributes, children, text_of),
        "hr" => Ok("---".to_owned()),
        // Every line of a quote starts with "> ", the empty ones between its paragraphs too.
        "blockquote" => Ok(blocks(children, text_of)?
            .split('\n')
            .map(|line| format!("> {line}"))
            .collect::<Vec<_>>()
            .join("\n")),
        _ => Err(Inexpressible),
    }
}

fn blocks(nodes: &[Tree], text_of: TextOf) -> Typed {
    let has_block = nodes
        .iter()
        .any(|node| matches!(node, Tree::Element { tag, .. } if is_block(tag)));
    // A message of one paragraph is stored without the paragraph tag.
    if !has_block {
        return inline(nodes, text_of);
    }
    let mut parts = Vec::new();
    for node in nodes {
        match node {
            Tree::Text(text) if text.trim().is_empty() => {}
            node => parts.push(block(node, text_of)?),
        }
    }
    Ok(parts.join("\n\n"))
}

fn markdown_of(html: &str, text_of: TextOf) -> Option<String> {
    blocks(&tree(content::tokenize(html))?, text_of).ok()
}

/// The text of HTML that holds nothing but text and line breaks, as plain-text servers get it.
fn plain_of(html: &str) -> Option<String> {
    let mut out = String::new();
    for node in content::tokenize(html) {
        match node {
            Node::Text(text) => out.push_str(&text),
            Node::Open(tag, _) if tag == "br" => out.push('\n'),
            Node::Close(tag) if tag == "br" => {}
            _ => return None,
        }
    }
    Some(out)
}

/// `html` as what a reader could tell apart: its tags, attributes and text. Left out is what
/// differs between the programs that write the same message: the `rel` and `target` each
/// sanitiser puts on links, and blank text between blocks.
fn readable(html: &str) -> Vec<Node> {
    let block_edge = |node: Option<&Node>| match node {
        None => true,
        Some(Node::Open(tag, _) | Node::Close(tag)) => is_block(tag) || tag == "li",
        Some(Node::Text(_)) => false,
    };
    let nodes = content::tokenize(html);
    let mut out = Vec::with_capacity(nodes.len());
    for (index, node) in nodes.iter().enumerate() {
        match node {
            Node::Text(text)
                if text.trim().is_empty()
                    && (block_edge(index.checked_sub(1).and_then(|i| nodes.get(i)))
                        || block_edge(nodes.get(index + 1))) => {}
            Node::Close(tag) if VOID_TAGS.contains(&tag.as_str()) => {}
            Node::Open(tag, attributes) => {
                let mut kept: Vec<(String, String)> = attributes
                    .iter()
                    .filter(|(name, _)| tag != "a" || (name != "rel" && name != "target"))
                    .cloned()
                    .collect();
                kept.sort();
                out.push(Node::Open(tag.clone(), kept));
            }
            node => out.push(node.clone()),
        }
    }
    out
}

/// Stored text HTML → what the user would type for it, or `None` when the message field cannot
/// express it (HTML written by another program). The result is only returned when
/// `wire::typed_to_html` turns it into the stored text again.
pub(crate) fn html_to_typed(html: &str, allow_html: bool) -> Option<String> {
    let stored = readable(html);
    let candidates = if allow_html {
        vec![markdown_of(html, as_typed), markdown_of(html, escaped)]
    } else {
        vec![plain_of(html)]
    };
    candidates
        .into_iter()
        .flatten()
        .find(|typed| readable(&wire::typed_to_html(typed, allow_html)) == stored)
        .map(|typed| typed.trim().to_owned())
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Piece {
    Space,
    Break,
    Picture,
    Other,
}

fn starts_with_tag(bytes: &[u8], name: &[u8]) -> bool {
    bytes.first() == Some(&b'<')
        && bytes.len() > name.len()
        && bytes[1..=name.len()].eq_ignore_ascii_case(name)
        && !bytes
            .get(name.len() + 1)
            .is_some_and(|b| b.is_ascii_alphanumeric() || *b == b'_')
}

/// The length of the `<img …>` tag `bytes` starts with; attribute values may hold a `>`.
fn picture_len(bytes: &[u8]) -> Option<usize> {
    if !starts_with_tag(bytes, b"img") {
        return None;
    }
    let mut quote = None;
    for (index, byte) in bytes.iter().enumerate().skip(4) {
        match (quote, byte) {
            (Some(open), byte) if open == *byte => quote = None,
            (Some(_), _) => {}
            (None, b'"' | b'\'') => quote = Some(*byte),
            (None, b'>') => return Some(index + 1),
            (None, _) => {}
        }
    }
    None
}

/// The length of the `<br>` or `<br/>` tag `bytes` starts with.
fn break_len(bytes: &[u8]) -> Option<usize> {
    if !starts_with_tag(bytes, b"br") {
        return None;
    }
    let mut at = 3;
    while bytes.get(at).is_some_and(u8::is_ascii_whitespace) {
        at += 1;
    }
    if bytes.get(at) == Some(&b'/') {
        at += 1;
    }
    (bytes.get(at) == Some(&b'>')).then_some(at + 1)
}

/// `html` cut into blanks, line breaks, pictures and everything else, each with where it ends.
fn pieces(html: &str) -> Vec<(Piece, usize)> {
    let bytes = html.as_bytes();
    let mut out: Vec<(Piece, usize)> = Vec::new();
    let mut at = 0;
    while at < bytes.len() {
        let rest = &bytes[at..];
        let (piece, len) = if let Some(len) = picture_len(rest) {
            (Piece::Picture, len)
        } else if let Some(len) = break_len(rest) {
            (Piece::Break, len)
        } else if rest[0].is_ascii_whitespace() {
            (Piece::Space, 1)
        } else {
            (Piece::Other, 1)
        };
        at += len;
        match out.last_mut() {
            Some((last, end)) if *last == piece && piece != Piece::Picture => *end = at,
            _ => out.push((piece, at)),
        }
    }
    out
}

/// How many of `pieces` are the pictures a message starts with: each with the line breaks after
/// it, and the blanks around them.
fn leading_pictures(pieces: &[(Piece, usize)]) -> usize {
    let kind = |index: usize| pieces.get(index).map(|(piece, _)| *piece);
    let skip_space = |index: usize| index + usize::from(kind(index) == Some(Piece::Space));
    let mut taken = 0;
    loop {
        let picture = skip_space(taken);
        if kind(picture) != Some(Piece::Picture) {
            break;
        }
        taken = picture + 1;
        loop {
            let line_break = skip_space(taken);
            if kind(line_break) != Some(Piece::Break) {
                break;
            }
            taken = line_break + 1;
        }
    }
    if taken == 0 { 0 } else { skip_space(taken) }
}

/// The index of the first of `pieces` that belongs to the pictures a message ends with: each
/// with the line breaks before it, and the blanks around them.
fn trailing_pictures(pieces: &[(Piece, usize)]) -> usize {
    let kind = |index: usize| pieces[index].0;
    let mut end = pieces.len();
    if end > 0 && kind(end - 1) == Piece::Space {
        end -= 1;
    }
    let mut start = pieces.len();
    while end > 0 && kind(end - 1) == Piece::Picture {
        end -= 1;
        while end > 0 && matches!(kind(end - 1), Piece::Space | Piece::Break) {
            end -= 1;
        }
        start = end;
    }
    start
}

/// The length of `<blockquote><b>name</b>: words</blockquote>` at the start of `body`.
fn html_quote_len(body: &str) -> Option<usize> {
    let name = body.strip_prefix("<blockquote><b>")?;
    let (name, rest) = name.split_once("</b>: ")?;
    let (words, _) = rest.split_once("</blockquote>")?;
    if name.contains('<') || words.contains('<') {
        return None;
    }
    Some(
        "<blockquote><b>".len() + name.len() + "</b>: ".len() + words.len() + "</blockquote>".len(),
    )
}

/// The length of `> name: words` and its line break at the start of `body`.
fn plain_quote_len(body: &str) -> Option<usize> {
    let rest = body
        .strip_prefix("&gt; ")
        .or_else(|| body.strip_prefix("> "))?;
    let line = rest.find(['<', '\n'])?;
    let end = match &rest[line..] {
        after if after.starts_with('\n') => 1,
        after => break_len(after.as_bytes())?,
    };
    Some(body.len() - rest.len() + line + end)
}

/// The quote a reply starts with, as `wire::quote_html` writes it for HTML and for plain-text
/// servers; empty when the message is no reply.
fn reply_quote(body: &str) -> &str {
    let Some(len) = html_quote_len(body).or_else(|| plain_quote_len(body)) else {
        return "";
    };
    // Only what the list shows as a reply header counts as the quote.
    let parsed = content::parse(&body[..len]).content;
    if parsed.reply.is_some() && parsed.blocks.is_empty() {
        &body[..len]
    } else {
        ""
    }
}

/// What editing the stored `body` would load into the message field, and what stays as it is.
/// `allow_html` is the server's setting, which decides how typed text is sent.
pub(crate) fn edit_source(body: &str, allow_html: bool) -> EditSource {
    let quote = reply_quote(body);
    let rest = &body[quote.len()..];
    let pieces = pieces(rest);
    let leading = leading_pictures(&pieces);
    let text_start = leading.checked_sub(1).map_or(0, |last| pieces[last].1);
    let trailing = leading + trailing_pictures(&pieces[leading..]);
    let text_end = trailing
        .checked_sub(1)
        .map_or(0, |last| pieces[last].1)
        .max(text_start);
    let (before, html, after) = (
        &rest[..text_start],
        &rest[text_start..text_end],
        &rest[text_end..],
    );
    if html.trim().is_empty() {
        return if before.is_empty() && after.is_empty() {
            EditSource::Unsupported
        } else {
            EditSource::Attachment
        };
    }
    match html_to_typed(html, allow_html) {
        Some(text) if !text.is_empty() => EditSource::Editable(EditableParts {
            text,
            quote: quote.to_owned(),
            before: before.to_owned(),
            after: after.to_owned(),
        }),
        _ => EditSource::Unsupported,
    }
}

#[cfg(test)]
mod tests;
