use parking_lot::Mutex;
use serene_types::PluginLogLine;
use std::collections::VecDeque;

/// In-memory ring buffer of one plugin's `host.log` lines.
pub(crate) struct LogBuffer {
    cap: usize,
    lines: Mutex<VecDeque<PluginLogLine>>,
}

impl LogBuffer {
    pub fn new(cap: usize) -> Self {
        LogBuffer {
            cap: cap.max(1),
            lines: Mutex::new(VecDeque::new()),
        }
    }

    pub fn push(&self, line: PluginLogLine) {
        let mut l = self.lines.lock();
        if l.len() >= self.cap {
            l.pop_front();
        }
        l.push_back(line);
    }

    /// Newest `limit` lines, oldest first (newest last).
    pub fn recent(&self, limit: usize) -> Vec<PluginLogLine> {
        let l = self.lines.lock();
        let skip = l.len().saturating_sub(limit);
        l.iter().skip(skip).cloned().collect()
    }
}
