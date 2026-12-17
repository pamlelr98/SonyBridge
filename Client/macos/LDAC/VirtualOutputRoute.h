#pragma once

#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>

// Core Audio may select the newly published HAL device before waitForDevice returns.
// Accept that transition only during publication. Later changes belong to the user.
static inline bool SHCCanAdoptVirtualOutput(AudioObjectID original, AudioObjectID current, AudioObjectID driver) {
    return original != kAudioObjectUnknown && driver != kAudioObjectUnknown &&
           (current == original || current == driver);
}
