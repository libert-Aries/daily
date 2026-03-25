pragma circom 2.0.0;

/*
 * 批量溯源电路（改进扩展）
 * 
 * 论文改进点：Jiang et al. 原框架逐条处理，本电路支持批量N条记录
 * 一个证明验证N张图片的来源，Gas成本降低约N倍
 * 
 * 适合论文实验Section：性能对比（单条 vs 批量）
 */

include "../node_modules/circomlib/circuits/poseidon.circom";

template BatchAIGCProvenance(N, PROMPT_LEN) {
    // 批量公开输入
    signal input prompt_commitments[N];
    signal input generation_commitments[N];
    signal input content_bindings[N];
    signal input model_ids[N];
    // 批量根哈希（Merkle-like聚合，可选）
    signal input batch_root;

    // 批量私密输入
    signal input prompts[N][PROMPT_LEN];
    signal input seeds[N];
    signal input image_hashes[N];

    // 对每条记录应用单条证明逻辑
    component pc_hashers[N];
    component gc_hashers[N];
    component cb_hashers[N];

    for (var j = 0; j < N; j++) {
        // 约束1：prompt_commitment
        pc_hashers[j] = Poseidon(PROMPT_LEN + 1);
        for (var i = 0; i < PROMPT_LEN; i++) {
            pc_hashers[j].inputs[i] <== prompts[j][i];
        }
        pc_hashers[j].inputs[PROMPT_LEN] <== seeds[j];
        pc_hashers[j].out === prompt_commitments[j];

        // 约束2：generation_commitment
        gc_hashers[j] = Poseidon(3);
        gc_hashers[j].inputs[0] <== prompt_commitments[j];
        gc_hashers[j].inputs[1] <== model_ids[j];
        gc_hashers[j].inputs[2] <== seeds[j];
        gc_hashers[j].out === generation_commitments[j];

        // 约束3：content_binding
        cb_hashers[j] = Poseidon(2);
        cb_hashers[j].inputs[0] <== image_hashes[j];
        cb_hashers[j].inputs[1] <== generation_commitments[j];
        cb_hashers[j].out === content_bindings[j];
    }

    // 批量根哈希：对所有generation_commitment聚合
    // 简化为前两个聚合示例（完整实现用Merkle Tree）
    component root_hasher = Poseidon(N);
    for (var j = 0; j < N; j++) {
        root_hasher.inputs[j] <== generation_commitments[j];
    }
    root_hasher.out === batch_root;
}

// 批量处理8条，适合论文实验
component main {public [prompt_commitments, generation_commitments, content_bindings, model_ids, batch_root]} 
    = BatchAIGCProvenance(8, 4);
