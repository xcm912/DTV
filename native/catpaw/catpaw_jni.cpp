#include <jni.h>
#include <node.h>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

extern "C" JNIEXPORT jint JNICALL
Java_com_hoowhoami_echotv_CatPawNode_startNode(JNIEnv* env, jobject, jobjectArray arguments) {
  std::vector<std::string> values;
  values.emplace_back("node");
  size_t total = 5;
  const jsize count = env->GetArrayLength(arguments);
  for (jsize index = 0; index < count; ++index) {
    auto item = static_cast<jstring>(env->GetObjectArrayElement(arguments, index));
    const char* text = env->GetStringUTFChars(item, nullptr);
    values.emplace_back(text);
    total += values.back().size() + 1;
    env->ReleaseStringUTFChars(item, text);
    env->DeleteLocalRef(item);
  }
  char* storage = static_cast<char*>(std::malloc(total));
  if (!storage) return -1;
  std::vector<char*> argv;
  char* cursor = storage;
  for (const auto& value : values) {
    argv.push_back(cursor);
    std::memcpy(cursor, value.c_str(), value.size() + 1);
    cursor += value.size() + 1;
  }
  argv.push_back(nullptr);
  const int result = node::Start(static_cast<int>(values.size()), argv.data());
  std::free(storage);
  return result;
}
