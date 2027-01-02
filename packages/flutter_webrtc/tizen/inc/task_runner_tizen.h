// Copyright 2024 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
#ifndef PACKAGES_FLUTTER_WEBRTC_TASK_RUNNER_TIZEN_H_
#define PACKAGES_FLUTTER_WEBRTC_TASK_RUNNER_TIZEN_H_

#include <glib.h>

#include <mutex>
#include <queue>
#include <thread>

#include "task_runner.h"

class TaskRunnerTizen : public TaskRunner {
 public:
  TaskRunnerTizen();
  ~TaskRunnerTizen() override;

  void EnqueueTask(TaskClosure task) override;

  bool RunsTasksOnCurrentThread() const override;

 private:
  static gboolean RunTask(gpointer data);
  std::mutex tasks_mutex_;
  std::queue<TaskClosure> tasks_;
  const std::thread::id thread_id_ = std::this_thread::get_id();
};

#endif  // PACKAGES_FLUTTER_WEBRTC_TASK_RUNNER_TIZEN_H_