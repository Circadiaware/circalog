#ifndef RUNNER_AMBIENT_LIGHT_H_
#define RUNNER_AMBIENT_LIGHT_H_

#include <flutter_linux/flutter_linux.h>

FlMethodChannel* create_light_channel(FlBinaryMessenger* messenger);

#endif  // RUNNER_AMBIENT_LIGHT_H_
