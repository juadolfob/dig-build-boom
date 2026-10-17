//! Reading metadata from piqueserver map `.txt` files.
//!
//! These files are Python modules. They are never executed: only top-level string assignments to
//! `name`, `author` and `description` are read, and everything else is reported as skipped.

/// Metadata read from a `.txt` file.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct TxtMetadata {
    pub name: Option<String>,
    pub author: Option<String>,
    pub description: Option<String>,
    /// Non-empty, non-comment lines that were not read (functions, imports, other settings…).
    pub skipped_lines: usize,
}

pub fn parse(text: &str) -> TxtMetadata {
    let mut out = TxtMetadata::default();
    for line in text.lines() {
        let trimmed = line.trim_end();
        if trimmed.trim_start().is_empty() || trimmed.trim_start().starts_with('#') {
            continue;
        }
        let top_level = !line.starts_with([' ', '\t']);
        let field = match parse_assignment(trimmed) {
            Some(("name", v)) if top_level => Some((&mut out.name, v)),
            Some(("author", v)) if top_level => Some((&mut out.author, v)),
            Some(("description", v)) if top_level => Some((&mut out.description, v)),
            _ => None,
        };
        let read = field.is_some();
        if let Some((slot, value)) = field {
            *slot = Some(value);
        }
        if !read {
            out.skipped_lines += 1;
        }
    }
    out
}

/// `key = 'value'` or `key = "value"` (with simple escapes), nothing else on the line except an
/// optional trailing comment.
fn parse_assignment(line: &str) -> Option<(&str, String)> {
    let (key, rest) = line.split_once('=')?;
    let key = key.trim();
    if !key.chars().all(|c| c.is_ascii_alphanumeric() || c == '_') || key.is_empty() {
        return None;
    }
    let rest = rest.trim_start();
    let quote = rest.chars().next().filter(|c| *c == '\'' || *c == '"')?;
    let mut value = String::new();
    let mut chars = rest[1..].chars();
    loop {
        match chars.next()? {
            '\\' => match chars.next()? {
                'n' => value.push('\n'),
                't' => value.push('\t'),
                other => value.push(other),
            },
            c if c == quote => break,
            c => value.push(c),
        }
    }
    let tail = chars.as_str().trim();
    (tail.is_empty() || tail.starts_with('#')).then_some((key, value))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn name_and_author_imported() {
        let meta = parse("name = 'Hallway'\nauthor = 'Someone'\n");
        assert_eq!(meta.name.as_deref(), Some("Hallway"));
        assert_eq!(meta.author.as_deref(), Some("Someone"));
        assert_eq!(meta.skipped_lines, 0);
    }

    #[test]
    fn script_content_ignored() {
        let text = r#"
name = "Island"
version = '1.0'
description = 'An \'island\' map'  # comment
from pyspades.constants import *

def get_spawn_location(connection):
    name = 'not top level'
    return (256, 256, 30)
"#;
        let meta = parse(text);
        assert_eq!(meta.name.as_deref(), Some("Island"));
        assert_eq!(meta.description.as_deref(), Some("An 'island' map"));
        assert_eq!(meta.author, None);
        assert_eq!(meta.skipped_lines, 5);
    }

    #[test]
    fn non_string_values_skipped() {
        let meta = parse("name = get_name()\nauthor = 'A' + 'B'\n");
        assert_eq!(meta.name, None);
        assert_eq!(meta.author, None);
        assert_eq!(meta.skipped_lines, 2);
    }
}
