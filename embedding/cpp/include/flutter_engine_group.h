// Copyright 2026 Samsung Electronics Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef FLUTTER_TIZEN_EMBEDDING_CPP_INCLUDE_FLUTTER_ENGINE_GROUP_H_
#define FLUTTER_TIZEN_EMBEDDING_CPP_INCLUDE_FLUTTER_ENGINE_GROUP_H_

#include <cstddef>
#include <memory>
#include <string>
#include <vector>

#include "flutter_engine.h"

// Owns a parent engine and engines spawned from it.
//
// All spawned engines share the parent's isolate group and graphics context.
// Engines use |FlutterDesktopUIThreadPolicy::kRunOnSeparateThread| because
// spawning requires independent task runners.
//
// Returned engine pointers remain valid until the group is destroyed. Destroy
// all views associated with these engines before destroying the group. The
// group shuts down child engines in reverse creation order, before their
// parent.
class FlutterEngineGroup {
 public:
  // Creates a group using the standard application bundle paths.
  FlutterEngineGroup();

  // Creates a group using explicit application bundle paths.
  FlutterEngineGroup(const std::string& assets_path,
                     const std::string& icu_data_path,
                     const std::string& aot_library_path);

  ~FlutterEngineGroup();

  FlutterEngineGroup(const FlutterEngineGroup&) = delete;
  FlutterEngineGroup& operator=(const FlutterEngineGroup&) = delete;

  // Creates and runs the parent engine, or spawns an already-running child
  // engine if the parent exists.
  //
  // The returned engine is owned by this group. Do not call Shutdown() or
  // RelinquishEngine() on it. |initial_route| must not be empty and applies to
  // spawned engines; the parent engine always uses the default route.
  FlutterEngine* CreateAndRunEngine(
      const std::string& dart_entrypoint = "",
      const std::vector<std::string>& dart_entrypoint_args = {},
      const std::string& initial_route = "/");

  // Returns an engine by creation order, or null if |index| is out of range.
  // Index zero is the parent engine.
  FlutterEngine* GetEngine(size_t index) const;

  size_t GetEngineCount() const { return engines_.size(); }

 private:
  std::string assets_path_;
  std::string icu_data_path_;
  std::string aot_library_path_;
  std::vector<std::unique_ptr<FlutterEngine>> engines_;
};

#endif  // FLUTTER_TIZEN_EMBEDDING_CPP_INCLUDE_FLUTTER_ENGINE_GROUP_H_
