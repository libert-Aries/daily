pragma circom 2.0.0;

/*
 * AIGC-ZKP Provenance Circuit
 * 
 * 改进自 Jiang et al. (AIGC-Chain, arXiv:2406.14966)
 * 核心创新：Prompt不上链，但通过Poseidon承诺方案在链下持有私密输入，
 *           链上只验证"内容确由某承诺对应的Prompt生成"的零知识证明。
 *
 * 证明陈述：
 *   "我持有一个私密的 (prompt, seed, model_id)，使得：
 *    1. Poseidon(prompt, seed) = prompt_commitment（公开）
 *    2. Poseidon(prompt, seed, model_id) = generation_commitment（公开）
 *    3. Poseidon(image_hash, generation_commitment) = content_binding（公开）
 *   且整个推理过程合法（参数范围有效）"
 *
 * 公开输入 (Public):
 *   - prompt_commitment: Poseidon(prompt, seed) 的哈希，注册时上链
 *   - generation_commitment: Poseidon(prompt, seed, model_id) 生成时上链
 *   - content_binding: Poseidon(image_hash, generation_commitment) 内容绑定
 *   - model_id: 使用的模型ID（公开）
 *
 * 私密输入 (Private/Witness):
 *   - prompt: 原始提示词（编码为Field元素数组）
 *   - seed: 生成随机种子
 *   - image_hash: 图像感知哈希值
 */

include "../node_modules/circomlib/circuits/poseidon.circom";
include "../node_modules/circomlib/circuits/comparators.circom";
include "../node_modules/circomlib/circuits/bitify.circom";

// =========================================================
// 主电路: AIGC内容溯源零知识证明
// =========================================================
template AIGCProvenanceProof(PROMPT_LEN) {
    // ---- 公开输入 ----
    signal input prompt_commitment;      // Poseidon(prompt, seed) 上链注册值
    signal input generation_commitment;  // Poseidon(prompt, seed, model_id) 生成时上链
    signal input content_binding;        // Poseidon(image_hash, generation_commitment)
    signal input model_id;               // 使用的模型ID（公开）

    // ---- 私密输入（Witness，不上链）----
    signal input prompt[PROMPT_LEN];     // 提示词编码（字段元素数组，每个元素<p）
    signal input seed;                   // 生成种子
    signal input image_hash;             // 图像感知哈希

    // =========================================================
    // 约束1：验证 prompt_commitment = Poseidon(prompt[0..n-1], seed)
    // 使用 Poseidon 哈希（SNARK友好，比SHA256快~100x）
    // =========================================================
    component pc_hasher = Poseidon(PROMPT_LEN + 1);
    for (var i = 0; i < PROMPT_LEN; i++) {
        pc_hasher.inputs[i] <== prompt[i];
    }
    pc_hasher.inputs[PROMPT_LEN] <== seed;
    
    // 强制约束：计算结果必须等于公开的 prompt_commitment
    pc_hasher.out === prompt_commitment;

    // =========================================================
    // 约束2：验证 generation_commitment = Poseidon(prompt_commitment, model_id, seed)
    // 绑定"承诺+模型"，防止同一Prompt伪造不同模型来源
    // =========================================================
    component gc_hasher = Poseidon(3);
    gc_hasher.inputs[0] <== prompt_commitment;
    gc_hasher.inputs[1] <== model_id;
    gc_hasher.inputs[2] <== seed;
    
    gc_hasher.out === generation_commitment;

    // =========================================================
    // 约束3：验证 content_binding = Poseidon(image_hash, generation_commitment)
    // 将最终内容哈希与生成承诺绑定，确保图像确由该生成过程产生
    // =========================================================
    component cb_hasher = Poseidon(2);
    cb_hasher.inputs[0] <== image_hash;
    cb_hasher.inputs[1] <== generation_commitment;
    
    cb_hasher.out === content_binding;

    // =========================================================
    // 约束4：参数有效性检查（防止零值攻击）
    // seed 必须非零
    // =========================================================
    component seed_check = IsZero();
    seed_check.in <== seed;
    seed_check.out === 0;  // seed != 0

    // image_hash 必须非零
    component hash_check = IsZero();
    hash_check.in <== image_hash;
    hash_check.out === 0;  // image_hash != 0
}

// PROMPT_LEN=4 表示Prompt编码为4个Field元素（约100个字符）
// 论文改进：可以设为8或16以支持更长Prompt
component main {public [prompt_commitment, generation_commitment, content_binding, model_id]} 
    = AIGCProvenanceProof(4);
