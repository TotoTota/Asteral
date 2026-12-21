// asteral-measure: how much memory llama-server would use with the same arguments, without using it.
//
// Run it with exactly the arguments Asteral passes to llama-server. It sets the model, the context, the DSpark draft
// and the vision projector up the way llama-server does, but in llama.cpp's no-allocation mode: the weights aren't
// read and no GPU memory is reserved, so measuring can't freeze the Mac. It prints one JSON object on stdout.
//
// Built next to llama-server by scripts/build-llama-inkling.sh, from Asteral's pinned llama.cpp. Mirrors
// tools/server/server-context.cpp (load_model) and common/fit.cpp (common_get_device_memory_data_impl) there.

#include "arg.h"
#include "common.h"
#include "speculative.h"
#include "llama.h"
#include "mtmd.h"
#include "gguf.h"
#include "../src/llama-ext.h"

#include <cstdio>
#include <map>
#include <string>

namespace {

struct sizes {
    double model = 0, context = 0, compute = 0;
    // Weights in a CPU buffer that is not plain host memory (CPU_REPACK: the copy llama.cpp makes of weights kept on
    // the CPU, e.g. with --n-cpu-ffn, in the layout its kernels want). Ordinary RAM, not memory-mapped.
    double repack = 0;
    double total() const { return model + context + compute; }
};

struct part {
    sizes device; // GPU memory (Metal buffers: wired while the engine runs)
    sizes host;   // ordinary RAM
};

part breakdown(const llama_context * ctx) {
    part p;
    for (const auto & [buft, mb] : llama_get_memory_breakdown(ctx)) {
        // CPU_REPACK says it isn't a host buffer (its layout isn't the tensor's), but it lives in RAM, not on the GPU.
        ggml_backend_dev_t dev = ggml_backend_buft_get_device(buft);
        const bool on_cpu = dev == nullptr || ggml_backend_dev_type(dev) == GGML_BACKEND_DEVICE_TYPE_CPU;
        if (!ggml_backend_buft_is_host(buft) && on_cpu) {
            p.host.repack += mb.model;
            p.host.context += mb.context;
            p.host.compute += mb.compute;
            continue;
        }
        sizes & s = ggml_backend_buft_is_host(buft) ? p.host : p.device;
        s.model += mb.model;
        s.context += mb.context;
        s.compute += mb.compute;
    }
    return p;
}

std::string json(const sizes & s) {
    char buf[200];
    snprintf(buf, sizeof(buf), "{\"model\":%.0f,\"context\":%.0f,\"compute\":%.0f,\"repack\":%.0f}",
             s.model, s.context, s.compute, s.repack);
    return buf;
}

std::string json(const part & p) {
    return "{\"device\":" + json(p.device) + ",\"host\":" + json(p.host) + "}";
}

std::string escape(const std::string & s) {
    std::string out;
    for (char c : s) {
        if (c == '"' || c == '\\') { out += '\\'; out += c; }
        else if ((unsigned char) c < 0x20) { out += ' '; }
        else { out += c; }
    }
    return out;
}

[[noreturn]] void fail(const std::string & why) {
    printf("{\"ok\":false,\"error\":\"%s\"}\n", escape(why).c_str());
    fflush(stdout);
    exit(1);
}

// How many target layers a DFlash/DSpark draft reads (its "<arch>.target_layers" array), 0 if none.
int64_t draft_target_layers(const std::string & path) {
    gguf_init_params gp = { /*.no_alloc =*/ true, /*.ctx =*/ nullptr };
    gguf_context * g = gguf_init_from_file(path.c_str(), gp);
    if (!g) return 0;
    int64_t n = 0;
    const int64_t arch_id = gguf_find_key(g, "general.architecture");
    if (arch_id >= 0 && gguf_get_kv_type(g, arch_id) == GGUF_TYPE_STRING) {
        const std::string key = std::string(gguf_get_val_str(g, arch_id)) + ".target_layers";
        const int64_t id = gguf_find_key(g, key.c_str());
        if (id >= 0 && gguf_get_kv_type(g, id) == GGUF_TYPE_ARRAY) n = (int64_t) gguf_get_arr_n(g, id);
    }
    gguf_free(g);
    return n;
}

} // namespace

int main(int argc, char ** argv) {
    common_params params;
    if (!common_params_parse(argc, argv, params, LLAMA_EXAMPLE_SERVER)) {
        fail("could not read the llama-server arguments");
    }
    // Quiet: only the JSON goes to stdout; llama.cpp's log goes to stderr at errors only.
    llama_log_set([](ggml_log_level level, const char * text, void *) {
        if (level == GGML_LOG_LEVEL_ERROR) fputs(text, stderr);
    }, nullptr);
    common_init();
    llama_backend_init();

    // Same output limits as llama-server (server_output_limits): one output per drafted token per sequence.
    {
        const auto limits = common_speculative_get_output_limits(
                params.n_batch, params.n_parallel, common_speculative_n_max(&params.speculative));
        params.n_outputs_max = limits.total;
        params.n_outputs_max_per_seq = limits.per_seq;
    }

    // Target model and context, measured without allocating (as common/fit.cpp does).
    llama_model_params mparams = common_model_params_to_llama(params);
    mparams.no_alloc = true;
    mparams.load_mode = LLAMA_LOAD_MODE_NONE;
    llama_context_params cparams = common_context_params_to_llama(params);

    llama_model * model = common_model_load(params.model.get_paths(), mparams);
    if (!model) fail("could not read the model file");
    llama_context * ctx = llama_init_from_model(model, cparams);
    if (!ctx) fail("could not set up the context (too large for this llama.cpp?)");
    const part target = breakdown(ctx);

    // DSpark/DFlash draft: its own context follows the target's (ctx_other), as common_speculative_init_result does.
    part draft;
    double layer_inputs = 0;
    bool has_draft = params.speculative.has_dft();
    llama_model * model_dft = nullptr;
    llama_context * ctx_dft = nullptr;
    if (has_draft) {
        common_params params_dft = common_base_params_to_speculative(params);
        llama_model_params mp = common_model_params_to_llama(params_dft);
        mp.no_alloc = true;
        mp.load_mode = LLAMA_LOAD_MODE_NONE;
        llama_context_params cp = common_context_params_to_llama(params_dft);
        cp.n_ctx = llama_n_ctx(ctx);
        cp.n_rs_seq = 0;
        cp.ctx_other = ctx;
        model_dft = common_model_load(params.speculative.draft.mparams.get_paths(), mp);
        if (!model_dft) fail("could not read the draft model file");
        ctx_dft = llama_init_from_model(model_dft, cp);
        if (!ctx_dft) fail("could not set up the draft context");
        draft = breakdown(ctx_dft);
        // The target keeps the hidden states the draft reads, on the GPU (layer_inp_dev: f32, n_batch rows)
        // and a copy in RAM; llama.cpp's breakdown doesn't list it.
        const int64_t n_layers = draft_target_layers(params.speculative.draft.mparams.path);
        layer_inputs = (double) n_layers * llama_model_n_embd(model) * llama_n_batch(ctx) * sizeof(float);
    }

    // Vision projector: llama.cpp's own worst-case estimate, the one llama-server uses for fitting.
    sizes mmproj_device, mmproj_host;
    int image_max_tokens = 0;
    bool image_non_causal = false;
    bool has_mmproj = !params.mmproj.path.empty();
    if (has_mmproj) {
        mtmd_context_params mp = mtmd_context_params_default();
        mp.use_gpu          = params.mmproj_use_gpu;
        mp.device           = params.mmproj_device;
        mp.print_timings    = false;
        mp.n_threads        = params.cpuparams.n_threads;
        mp.flash_attn_type  = params.flash_attn_type;
        mp.warmup           = params.warmup;
        mp.image_min_tokens = params.image_min_tokens;
        mp.image_max_tokens = params.image_max_tokens;
        mp.batch_max_tokens = params.mtmd_batch_max_tokens;
        const mtmd_memory_usage usage = mtmd_get_memory_usage(params.mmproj.path.c_str(), mp);
        if (usage.backend_mem_usage.empty()) fail("could not measure the vision projector");
        // With non-causal attention an image must fit in one batch: llama-server refuses a smaller -ub.
        image_max_tokens = usage.image_max_tokens;
        image_non_causal = usage.use_non_causal;
        for (const auto & [dev, size] : usage.backend_mem_usage) {
            const bool host = dev == nullptr || ggml_backend_dev_type(dev) == GGML_BACKEND_DEVICE_TYPE_CPU;
            (host ? mmproj_host : mmproj_device).model += (double) size;
        }
    }

    // What Metal reports for this Mac (its recommended working set is the GPU limit).
    double gpu_free = 0, gpu_total = 0;
    for (size_t i = 0; i < ggml_backend_dev_count(); i++) {
        ggml_backend_dev_t dev = ggml_backend_dev_get(i);
        if (ggml_backend_dev_type(dev) == GGML_BACKEND_DEVICE_TYPE_GPU) {
            size_t f = 0, t = 0;
            ggml_backend_dev_memory(dev, &f, &t);
            gpu_free = (double) f;
            gpu_total = (double) t;
            break;
        }
    }

    printf("{\"ok\":true,\"n_ctx\":%u,\"n_batch\":%u,\"n_ubatch\":%u,\"target\":%s,\"draft\":%s,"
           "\"draft_layer_inputs\":%.0f,\"mmproj\":{\"device\":%s,\"host\":%s,\"image_max_tokens\":%d,\"non_causal\":%s},"
           "\"gpu_free\":%.0f,\"gpu_total\":%.0f}\n",
           llama_n_ctx(ctx), llama_n_batch(ctx), llama_n_ubatch(ctx), json(target).c_str(),
           has_draft ? json(draft).c_str() : "null", layer_inputs,
           json(mmproj_device).c_str(), json(mmproj_host).c_str(), image_max_tokens, image_non_causal ? "true" : "false",
           gpu_free, gpu_total);
    fflush(stdout);

    if (ctx_dft) llama_free(ctx_dft);
    if (model_dft) llama_model_free(model_dft);
    llama_free(ctx);
    llama_model_free(model);
    llama_backend_free();
    return 0;
}
