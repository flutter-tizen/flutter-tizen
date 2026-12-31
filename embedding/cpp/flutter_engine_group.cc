// Copyright 2026 Samsung Electronics Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include "include/flutter_engine_group.h"

#include <flutter_tizen.h>

FlutterEngineGroup::FlutterEngineGroup()
    : FlutterEngineGroup("../res/flutter_assets", "../res/icudtl.dat",
                         "../lib/libapp.so") {}

FlutterEngineGroup::FlutterEngineGroup(const std::string& assets_path,
                                       const std::string& icu_data_path,
                                       const std::string& aot_library_path)
    : assets_path_(assets_path),
      icu_data_path_(icu_data_path),
      aot_library_path_(aot_library_path) {}

FlutterEngineGroup::~FlutterEngineGroup() {
  while (!engines_.empty()) {
    engines_.pop_back();
  }
}

FlutterEngine* FlutterEngineGroup::CreateEngine(
    const std::string& dart_entrypoint,
    const std::vector<std::string>& dart_entrypoint_args) {
  if (!engines_.empty()) {
    return nullptr;
  }
  auto engine = FlutterEngine::Create(
      assets_path_, icu_data_path_, aot_library_path_, dart_entrypoint,
      dart_entrypoint_args, FlutterDesktopUIThreadPolicy::kRunOnSeparateThread);
  if (!engine) {
    return nullptr;
  }
  engines_.push_back(std::move(engine));
  return engines_.back().get();
}

FlutterEngine* FlutterEngineGroup::CreateAndRunEngine(
    const std::string& dart_entrypoint,
    const std::vector<std::string>& dart_entrypoint_args,
    const std::string& initial_route) {
  if (initial_route.empty()) {
    return nullptr;
  }

  if (engines_.empty()) {
    FlutterEngine* engine = CreateEngine(dart_entrypoint, dart_entrypoint_args);
    if (!engine) {
      return nullptr;
    }
    if (!RunEngine(engine, initial_route)) {
      engines_.pop_back();
      return nullptr;
    }
    return engine;
  }

  FlutterDesktopSpawnConfig config = {};
  config.struct_size = sizeof(FlutterDesktopSpawnConfig);
  config.dart_entrypoint =
      dart_entrypoint.empty() ? nullptr : dart_entrypoint.c_str();
  config.initial_route = initial_route.c_str();

  std::vector<const char*> args;
  args.reserve(dart_entrypoint_args.size());
  for (const std::string& arg : dart_entrypoint_args) {
    args.push_back(arg.c_str());
  }
  config.dart_entrypoint_argc = args.size();
  config.dart_entrypoint_argv = args.data();

  FlutterDesktopEngineRef handle =
      FlutterDesktopEngineSpawn(engines_.front()->GetEngine(), config);
  if (!handle) {
    return nullptr;
  }
  auto engine = std::unique_ptr<FlutterEngine>(new FlutterEngine(handle));
  engines_.push_back(std::move(engine));
  return engines_.back().get();
}

bool FlutterEngineGroup::RunEngine(FlutterEngine* engine,
                                   const std::string& initial_route) {
  if (engine == nullptr || initial_route.empty()) {
    return false;
  }

  auto engine_it = engines_.begin();
  while (engine_it != engines_.end() && engine_it->get() != engine) {
    ++engine_it;
  }
  if (engine_it == engines_.end()) {
    return false;
  }
  if (engine_it != engines_.begin()) {
    // Spawned children are already running when CreateAndRunEngine returns.
    return false;
  }
  return engine->Run();
}

FlutterEngine* FlutterEngineGroup::GetEngine(size_t index) const {
  if (index >= engines_.size()) {
    return nullptr;
  }
  return engines_[index].get();
}
