#include <android/log.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

// Zygisk API v4, from topjohnwu/zygisk-module-sample at 7bb941ac8edfcffd1d23761e401c45ca95409dc1.
#include "zygisk_v4.hpp"

static_assert(ZYGISK_API_VERSION == 4);

namespace {

constexpr char kTag[] = "MuneotSoter";
constexpr char kPackage[] = "com.tencent.mm";

bool clearException(JNIEnv *env) {
    if (!env->ExceptionCheck()) {
        return false;
    }
    env->ExceptionClear();
    return true;
}

bool setBuildField(JNIEnv *env, jclass cls, const char *name, const char *value) {
    const jfieldID field = env->GetStaticFieldID(cls, name, "Ljava/lang/String;");
    if (clearException(env) || !field) {
        return false;
    }

    const jstring text = env->NewStringUTF(value);
    if (clearException(env) || !text) {
        return false;
    }

    env->SetStaticObjectField(cls, field, text);
    const bool applied = !clearException(env);
    env->DeleteLocalRef(text);
    return applied;
}

class WeChatSoterModule : public zygisk::ModuleBase {
public:
    void onLoad(zygisk::Api *api, JNIEnv *env) override {
        api_ = api;
        env_ = env;
    }

    void preAppSpecialize(zygisk::AppSpecializeArgs *args) override {
        const jstring niceName = args->nice_name;
        if (niceName) {
            const char *name = env_->GetStringUTFChars(niceName, nullptr);
            if (!clearException(env_) && name) {
                constexpr size_t prefixLength = sizeof(kPackage) - 1;
                if (strncmp(name, kPackage, prefixLength) == 0 &&
                    (name[prefixLength] == '\0' || name[prefixLength] == ':')) {
                    processName_ = strdup(name);
                }
                env_->ReleaseStringUTFChars(niceName, name);
            }
        }
        if (!processName_) {
            api_->setOption(zygisk::DLCLOSE_MODULE_LIBRARY);
        }
    }

    void preServerSpecialize(zygisk::ServerSpecializeArgs *) override {
        api_->setOption(zygisk::DLCLOSE_MODULE_LIBRARY);
    }

    void postAppSpecialize(const zygisk::AppSpecializeArgs *) override {
        if (!processName_) {
            return;
        }

        int applied = 0;
        const jclass build = env_->FindClass("android/os/Build");
        if (!clearException(env_) && build) {
            applied += setBuildField(env_, build, "MANUFACTURER", "Xiaomi");
            applied += setBuildField(env_, build, "MODEL", "M332BF");
            applied += setBuildField(env_, build, "DISPLAY", "CP2A.260605.016");
            env_->DeleteLocalRef(build);
        }

        const jclass version = env_->FindClass("android/os/Build$VERSION");
        if (!clearException(env_) && version) {
            applied += setBuildField(env_, version, "RELEASE", "17");
            applied += setBuildField(env_, version, "INCREMENTAL", "OS4.0.11.0.XHPCNXM");
            env_->DeleteLocalRef(version);
        }

        if (applied == 5) {
            __android_log_print(ANDROID_LOG_INFO, kTag,
                                "[MuneotSoter] Applied 5 Build fields for %s", processName_);
        } else {
            __android_log_print(ANDROID_LOG_WARN, kTag,
                                "[MuneotSoter] Applied %d of 5 Build fields for %s", applied,
                                processName_);
        }
        free(processName_);
        processName_ = nullptr;
    }

private:
    zygisk::Api *api_ = nullptr;
    JNIEnv *env_ = nullptr;
    char *processName_ = nullptr;
};

}  // namespace

REGISTER_ZYGISK_MODULE(WeChatSoterModule)
