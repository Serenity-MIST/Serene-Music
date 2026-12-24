//! The optional AI, behind [`crate::ai_api`]: keys, calls, and what is done
//! with the answers.

pub(crate) mod ask;
pub(crate) mod client;
pub(crate) mod keys;
#[cfg(test)]
mod tests;
