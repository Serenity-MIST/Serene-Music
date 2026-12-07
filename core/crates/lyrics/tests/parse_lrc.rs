use serene_lyrics::{line_at, parse_lrc};
use serene_types::LrcLine;
use serene_types::fakes::data::{NEON_TIDES_LINES, NEON_TIDES_LRC};

fn l(ms: u64, t: &str) -> LrcLine {
    LrcLine {
        start_ms: ms,
        text: t.into(),
    }
}

#[test]
fn fraction_lengths() {
    let got = parse_lrc("[00:01]a\n[00:02.5]b\n[00:03.25]c\n[00:04.125]d\n[00:05.1234]e");
    let ms: Vec<u64> = got.iter().map(|x| x.start_ms).collect();
    assert_eq!(ms, vec![1000, 2500, 3250, 4125, 5123]);
}

#[test]
fn big_and_short_minutes() {
    let got = parse_lrc("[1:05.00]a\n[75:00.00]b\n[100:00]c");
    assert_eq!(got[0].start_ms, 65_000);
    assert_eq!(got[1].start_ms, 75 * 60_000);
    assert_eq!(got[2].start_ms, 100 * 60_000);
}

#[test]
fn multiple_tags_per_line() {
    let got = parse_lrc("[00:45.50][00:12.00] chorus ");
    assert_eq!(got, vec![l(12_000, "chorus"), l(45_500, "chorus")]);
}

#[test]
fn offset_positive_subtracts_negative_adds_and_clamps() {
    let got = parse_lrc("[offset:+500]\n[00:00.20]a\n[00:01.00]b");
    assert_eq!(got, vec![l(0, "a"), l(500, "b")]);
    let got = parse_lrc("[00:01.00]b\n[offset:-250]");
    assert_eq!(got, vec![l(1250, "b")]);
    let got = parse_lrc("[offset: 100 ]\n[00:01.00]b");
    assert_eq!(got, vec![l(900, "b")]);
}

#[test]
fn metadata_and_untimed_lines_skipped() {
    let text = "[ar:A]\n[ti:T]\n[al:Al]\n[by:me]\n[length: 03:45]\n[re:x]\n[ve:1]\njust words\n\n[00:01.00]hi";
    assert_eq!(parse_lrc(text), vec![l(1000, "hi")]);
}

#[test]
fn crlf_bom_and_trim() {
    let got = parse_lrc("\u{feff}[00:01.00]  one \r\n[00:02.00]two\r\n");
    assert_eq!(got, vec![l(1000, "one"), l(2000, "two")]);
}

#[test]
fn empty_text_lines_kept_as_gaps() {
    let got = parse_lrc("[00:01.00]a\n[00:02.00]\n[00:03.00]b");
    assert_eq!(got[1], l(2000, ""));
    assert_eq!(got.len(), 3);
}

#[test]
fn sorted_and_stable() {
    let got = parse_lrc("[00:05.00]late\n[00:01.00]x\n[00:01.00]y\n[00:03.00]mid");
    let t: Vec<&str> = got.iter().map(|x| x.text.as_str()).collect();
    assert_eq!(t, vec!["x", "y", "mid", "late"]);
}

#[test]
fn bad_tags_and_empty_input() {
    assert!(parse_lrc("").is_empty());
    assert!(parse_lrc("[ab:cd]x\n[00:xx]y\n[:12]z\n[00:]w").is_empty());
    // brackets inside the lyric text survive
    assert_eq!(
        parse_lrc("[00:01.00]hi [there]"),
        vec![l(1000, "hi [there]")]
    );
}

#[test]
fn sample_file_matches_fake_data() {
    let got = parse_lrc(NEON_TIDES_LRC);
    assert_eq!(got.len(), NEON_TIDES_LINES);
    assert_eq!(
        got[0],
        l(12_000, "City lights are pulling at the shoreline")
    );
    assert_eq!(got[2].start_ms, 23_250);
    assert_eq!(
        got.iter()
            .filter(|x| x.text == "Neon tides, carry me home")
            .count(),
        2
    );
    assert!(got.windows(2).all(|w| w[0].start_ms <= w[1].start_ms));
}

#[test]
fn line_at_edges() {
    let lines = vec![l(1000, "a"), l(2000, "b"), l(2000, "b2"), l(5000, "c")];
    assert_eq!(line_at(&[], 10), None);
    assert_eq!(line_at(&lines, 0), None);
    assert_eq!(line_at(&lines, 999), None);
    assert_eq!(line_at(&lines, 1000), Some(0));
    assert_eq!(line_at(&lines, 1999), Some(0));
    assert_eq!(line_at(&lines, 2000), Some(2));
    assert_eq!(line_at(&lines, 4999), Some(2));
    assert_eq!(line_at(&lines, 5000), Some(3));
    assert_eq!(line_at(&lines, u64::MAX), Some(3));
}
