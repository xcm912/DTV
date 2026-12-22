#ifndef RUNNER_DTV_WINDOW_MESSAGES_H_
#define RUNNER_DTV_WINDOW_MESSAGES_H_

#include <windows.h>

// Private message used by a second DTV process to activate the first one.
constexpr UINT kDtvActivateInstanceMessage = WM_APP + 0x4454;

#endif  // RUNNER_DTV_WINDOW_MESSAGES_H_
