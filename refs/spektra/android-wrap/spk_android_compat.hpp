// Android libc++ disables std::jthread below API 30. The engine only uses it
// for one setup-time join-all fan-out (cam16.cpp), so a minimal join-on-destroy
// wrapper keeps the upstream source untouched.
#pragma once

#ifdef __cplusplus
#include <thread>
#include <utility>

#if defined(__ANDROID__) && defined(_LIBCPP_VERSION)
namespace std {
class jthread {
 public:
  jthread() noexcept = default;
  template <class F, class... Args>
  explicit jthread(F&& f, Args&&... args)
      : t_(std::forward<F>(f), std::forward<Args>(args)...) {}
  jthread(jthread&&) noexcept = default;
  jthread& operator=(jthread&&) noexcept = default;
  jthread(const jthread&) = delete;
  jthread& operator=(const jthread&) = delete;
  ~jthread() {
    if (t_.joinable()) t_.join();
  }
  bool joinable() const noexcept { return t_.joinable(); }
  void join() { t_.join(); }
  void detach() { t_.detach(); }
  std::thread::id get_id() const noexcept { return t_.get_id(); }

 private:
  std::thread t_;
};
}  // namespace std
#endif

#endif  // __cplusplus
