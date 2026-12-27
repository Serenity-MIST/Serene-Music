#ifndef RUNNER_PC_FACTS_H_
#define RUNNER_PC_FACTS_H_

#include <flutter/encodable_value.h>

// What Serene's log says about this PC: graphics cards, memory, Windows.
flutter::EncodableMap PcFacts();

// What Serene holds right now. Sizes are in bytes.
flutter::EncodableMap PcMemory();

// The speakers or headphones Windows plays on now.
flutter::EncodableMap PcSound();

// Hands freed memory back to Windows.
void ReleaseFreedMemory();

#endif  // RUNNER_PC_FACTS_H_
