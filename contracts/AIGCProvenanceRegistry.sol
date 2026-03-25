// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title AIGCProvenanceRegistry
 * @notice ZKP增强的AIGC内容溯源注册表
 *
 * 改进自 Jiang et al. AIGC-Chain (arXiv:2406.14966) 
 * 核心改进：
 *   原框架: 存储 description_hash（SHA256，可被枚举攻击）
 *   本合约: 存储 Poseidon承诺 + ZKP验证，Prompt零知识保护
 *
 * 部署网络: Polygon Amoy Testnet (测试0 Gas费)
 *           或 Ethereum Sepolia Testnet
 */

interface IGroth16Verifier {
    function verifyProof(
        uint[2] calldata _pA,
        uint[2][2] calldata _pB,
        uint[2] calldata _pC,
        uint[4] calldata _pubSignals
    ) external view returns (bool);
}

contract AIGCProvenanceRegistry {
    
    // =========================================================
    // 数据结构（对应Jiang et al.世界状态8属性 - ZKP增强版）
    // =========================================================
    struct AIGCRecord {
        bytes32 productId;          // 唯一产品ID
        uint256 modelId;            // 生成模型ID
        uint256 promptCommitment;   // Poseidon(prompt, seed) - 替代原框架的description_hash
        uint256 generationCommitment;// Poseidon(promptCommitment, modelId, seed)
        uint256 contentBinding;     // Poseidon(imageHash, generationCommitment)
        uint256 timestamp;          // 生成时间戳
        address owner;              // 内容所有者
        RecordStatus status;        // 状态
        bool zkpVerified;           // ZKP证明是否已验证
    }
    
    enum RecordStatus { Created, Verified, Transferred, Disputed }
    
    // =========================================================
    // 状态变量
    // =========================================================
    address public admin;
    IGroth16Verifier public verifier;  // Groth16验证合约
    
    // productId => AIGCRecord
    mapping(bytes32 => AIGCRecord) public records;
    
    // owner => productId[]
    mapping(address => bytes32[]) public ownerProducts;
    
    // contentBinding => productId（防重复注册）
    mapping(uint256 => bytes32) public contentIndex;
    
    // 模型注册表（对应论文中的model_id管理）
    mapping(uint256 => string) public modelRegistry;
    uint256 public modelCount;
    
    // =========================================================
    // 事件
    // =========================================================
    event ContentRegistered(
        bytes32 indexed productId,
        address indexed owner,
        uint256 modelId,
        uint256 promptCommitment,
        uint256 timestamp
    );
    
    event ProvenanceVerified(
        bytes32 indexed productId,
        address verifier_addr,
        bool success,
        uint256 timestamp
    );
    
    event OwnershipTransferred(
        bytes32 indexed productId,
        address from,
        address to,
        uint256 timestamp
    );
    
    // =========================================================
    // 构造函数
    // =========================================================
    constructor(address _verifierContract) {
        admin = msg.sender;
        verifier = IGroth16Verifier(_verifierContract);
        
        // 初始化模型注册表（对应论文MODEL_REGISTRY）
        modelRegistry[0] = "stable-diffusion-v1-5";
        modelRegistry[1] = "stable-diffusion-xl-base-1.0";
        modelRegistry[2] = "dall-e-3";
        modelRegistry[3] = "midjourney-v6";
        modelRegistry[4] = "flux-1-dev";
        modelRegistry[5] = "pixart-sigma";
        modelCount = 6;
    }
    
    // =========================================================
    // 核心功能1：内容注册
    // 对应 Jiang et al. 数据上传阶段
    // =========================================================
    
    /**
     * @notice 注册AIGC内容（不暴露Prompt）
     * @param modelId 生成模型ID
     * @param promptCommitment Poseidon(prompt_fields, seed) - 链下计算，Prompt不上传
     * @param generationCommitment Poseidon(promptCommitment, modelId, seed)
     * @param contentBinding Poseidon(imageHash, generationCommitment)
     */
    function registerContent(
        uint256 modelId,
        uint256 promptCommitment,
        uint256 generationCommitment,
        uint256 contentBinding
    ) external returns (bytes32 productId) {
        require(promptCommitment != 0, "Invalid prompt commitment");
        require(generationCommitment != 0, "Invalid generation commitment");
        require(contentBinding != 0, "Invalid content binding");
        require(contentIndex[contentBinding] == bytes32(0), "Content already registered");
        
        // 生成唯一产品ID
        productId = keccak256(abi.encodePacked(
            msg.sender, modelId, promptCommitment, 
            generationCommitment, block.timestamp
        ));
        
        records[productId] = AIGCRecord({
            productId: productId,
            modelId: modelId,
            promptCommitment: promptCommitment,
            generationCommitment: generationCommitment,
            contentBinding: contentBinding,
            timestamp: block.timestamp,
            owner: msg.sender,
            status: RecordStatus.Created,
            zkpVerified: false
        });
        
        ownerProducts[msg.sender].push(productId);
        contentIndex[contentBinding] = productId;
        
        emit ContentRegistered(
            productId, msg.sender, modelId, 
            promptCommitment, block.timestamp
        );
        
        return productId;
    }
    
    // =========================================================
    // 核心功能2：ZKP证明验证
    // 改进点：原框架无ZKP，任何人验证需要知道原始数据
    //         本合约：完全链上ZKP验证，无需暴露Prompt
    // =========================================================
    
    /**
     * @notice 提交ZKP证明，验证内容溯源
     * @param productId 产品ID
     * @param pA Groth16证明参数
     * @param pB Groth16证明参数
     * @param pC Groth16证明参数
     *
     * 公开信号顺序（与电路circuit.circom对应）：
     * [0] promptCommitment
     * [1] generationCommitment  
     * [2] contentBinding
     * [3] modelId
     */
    function submitZKProof(
        bytes32 productId,
        uint[2] calldata pA,
        uint[2][2] calldata pB,
        uint[2] calldata pC
    ) external {
        AIGCRecord storage record = records[productId];
        require(record.productId != bytes32(0), "Record not found");
        require(record.owner == msg.sender, "Not owner");
        
        // 构建公开信号（从链上记录获取，无需调用者提供）
        uint[4] memory pubSignals = [
            record.promptCommitment,
            record.generationCommitment,
            record.contentBinding,
            record.modelId
        ];
        
        // 链上验证ZKP证明
        bool isValid = verifier.verifyProof(pA, pB, pC, pubSignals);
        
        if (isValid) {
            record.zkpVerified = true;
            record.status = RecordStatus.Verified;
        }
        
        emit ProvenanceVerified(productId, msg.sender, isValid, block.timestamp);
    }
    
    // =========================================================
    // 核心功能3：内容溯源查询（任何人可查）
    // =========================================================
    
    /**
     * @notice 根据contentBinding查询溯源信息
     * @param contentBinding 待查询内容的Poseidon绑定哈希
     * @return 溯源记录（不包含Prompt）
     */
    function queryByContent(uint256 contentBinding) 
        external view returns (
            bytes32 productId,
            uint256 modelId,
            string memory modelName,
            address owner,
            uint256 timestamp,
            bool zkpVerified,
            RecordStatus status
        ) 
    {
        productId = contentIndex[contentBinding];
        require(productId != bytes32(0), "Content not found in registry");
        
        AIGCRecord memory record = records[productId];
        return (
            record.productId,
            record.modelId,
            modelRegistry[record.modelId],
            record.owner,
            record.timestamp,
            record.zkpVerified,
            record.status
        );
    }
    
    /**
     * @notice 根据productId获取完整记录
     */
    function getRecord(bytes32 productId) 
        external view returns (AIGCRecord memory) 
    {
        return records[productId];
    }
    
    // =========================================================
    // 核心功能4：所有权转移
    // 对应 Jiang et al. 版权交易阶段
    // =========================================================
    
    function transferOwnership(bytes32 productId, address newOwner) external {
        AIGCRecord storage record = records[productId];
        require(record.owner == msg.sender, "Not owner");
        require(record.zkpVerified, "ZKP not verified, cannot transfer");
        require(newOwner != address(0), "Invalid new owner");
        
        address previousOwner = record.owner;
        record.owner = newOwner;
        record.status = RecordStatus.Transferred;
        
        ownerProducts[newOwner].push(productId);
        
        emit OwnershipTransferred(productId, previousOwner, newOwner, block.timestamp);
    }
    
    // =========================================================
    // 工具函数
    // =========================================================
    
    function getOwnerProducts(address owner) 
        external view returns (bytes32[] memory) 
    {
        return ownerProducts[owner];
    }
    
    function addModel(string calldata modelName) external {
        require(msg.sender == admin, "Not admin");
        modelRegistry[modelCount] = modelName;
        modelCount++;
    }
}
