#!/bin/bash
# =============================================================
# AIGC-ZKP 实验环境一键搭建脚本
# 改进自 Jiang et al. AIGC-Chain (arXiv:2406.14966)
# =============================================================
set -e

echo "=================================================="
echo " AIGC-ZKP Provenance - 环境搭建脚本"
echo " 操作系统: Ubuntu 20.04+ / macOS 12+"
echo "=================================================="

PROJECT_DIR=$(pwd)
CIRCUITS_DIR="$PROJECT_DIR/circuits"

# ----------------------------------------------------------
# Step 1: 安装基础依赖
# ----------------------------------------------------------
echo -e "\n[Step 1] 安装基础依赖..."

# 检查Node.js
if ! command -v node &> /dev/null; then
    echo "  安装Node.js v20..."
    curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
    sudo apt-get install -y nodejs
fi
echo "  Node.js: $(node --version)"

# 检查Rust（circom依赖）
if ! command -v rustup &> /dev/null; then
    echo "  安装Rust..."
    curl --proto '=https' --tlsv1.2 https://sh.rustup.rs -sSf | sh -s -- -y
    source ~/.cargo/env
fi
echo "  Rust: $(rustc --version)"

# ----------------------------------------------------------
# Step 2: 安装 Circom 编译器
# ----------------------------------------------------------
echo -e "\n[Step 2] 安装 Circom 编译器..."

if ! command -v circom &> /dev/null; then
    git clone https://github.com/iden3/circom.git /tmp/circom
    cd /tmp/circom
    cargo build --release
    cargo install --path circom
    cd "$PROJECT_DIR"
fi
echo "  Circom: $(circom --version)"

# ----------------------------------------------------------
# Step 3: 安装 snarkjs 和电路依赖库
# ----------------------------------------------------------
echo -e "\n[Step 3] 安装 snarkjs 和 circomlib..."

npm install -g snarkjs
npm install circomlib circomlibjs snarkjs

echo "  snarkjs: $(snarkjs --version 2>&1 | head -1)"

# ----------------------------------------------------------
# Step 4: 安装 Python 依赖
# ----------------------------------------------------------
echo -e "\n[Step 4] 安装 Python 依赖..."

pip install -q Pillow imagehash poseidon-py tqdm numpy web3 requests

# 可选：安装 diffusers（用于真实图像生成）
echo "  [可选] 安装 diffusers (需要GPU)..."
echo "  执行: pip install diffusers transformers accelerate torch"

# ----------------------------------------------------------
# Step 5: 安装 Hardhat（合约部署）
# ----------------------------------------------------------
echo -e "\n[Step 5] 安装 Hardhat..."

npm install --save-dev hardhat @nomicfoundation/hardhat-toolbox ethers

# ----------------------------------------------------------
# Step 6: 编译 Circom 电路
# ----------------------------------------------------------
echo -e "\n[Step 6] 编译 Circom 电路..."

mkdir -p "$CIRCUITS_DIR"
cd "$CIRCUITS_DIR"

# 编译主电路
echo "  编译 aigc_provenance.circom..."
circom ../circuits/aigc_provenance.circom \
    --wasm \
    --r1cs \
    --sym \
    --output "$CIRCUITS_DIR"

echo "  编译 batch_provenance.circom..."
circom ../circuits/batch_provenance.circom \
    --wasm \
    --r1cs \
    --sym \
    --output "$CIRCUITS_DIR"

echo "  电路约束数:"
snarkjs r1cs info aigc_provenance.r1cs
cd "$PROJECT_DIR"

# ----------------------------------------------------------
# Step 7: Trusted Setup（Powers of Tau 仪式）
# ----------------------------------------------------------
echo -e "\n[Step 7] Trusted Setup..."

cd "$CIRCUITS_DIR"

# 下载预生成的 powers of tau 文件（14阶，约100万约束内足够）
# pot14 支持 2^14 = 16384 个约束（本电路约1000个约束）
if [ ! -f "pot14_final.ptau" ]; then
    echo "  下载 powers of tau 文件..."
    # 方案A: 从hermez官方下载（需要梯子，约512MB）
    # wget https://hermez.s3-eu-west-1.amazonaws.com/powersOfTau28_hez_final_14.ptau -O pot14_final.ptau
    
    # 方案B: 本地生成（速度较慢但不需要网络）
    echo "  本地生成 powers of tau（用于开发测试）..."
    snarkjs powersoftau new bn128 14 pot14_0000.ptau -v
    echo "zkp-aigc-test" | snarkjs powersoftau contribute pot14_0000.ptau pot14_0001.ptau --name="test" -v
    snarkjs powersoftau prepare phase2 pot14_0001.ptau pot14_final.ptau -v
fi

echo "  Powers of Tau 准备完成"

# ----------------------------------------------------------
# Step 8: 生成 zkey（每个电路）
# ----------------------------------------------------------
echo -e "\n[Step 8] 生成 zkey..."

# aigc_provenance 电路
if [ ! -f "aigc_provenance_final.zkey" ]; then
    snarkjs groth16 setup aigc_provenance.r1cs pot14_final.ptau aigc_provenance_0000.zkey
    echo "contribution1" | snarkjs zkey contribute aigc_provenance_0000.zkey aigc_provenance_final.zkey --name="contribution1" -v
    snarkjs zkey export verificationkey aigc_provenance_final.zkey verification_key.json
fi

# 导出 Solidity 验证合约
snarkjs zkey export solidityverifier aigc_provenance_final.zkey ../contracts/Groth16Verifier.sol
echo "  ✓ Verifier.sol 已生成: contracts/Groth16Verifier.sol"

cd "$PROJECT_DIR"

# ----------------------------------------------------------
# Step 9: 部署测试合约（本地hardhat网络）
# ----------------------------------------------------------
echo -e "\n[Step 9] 部署测试合约..."

cat > hardhat.config.js << 'EOF'
require("@nomicfoundation/hardhat-toolbox");

module.exports = {
  solidity: {
    version: "0.8.20",
    settings: {
      optimizer: { enabled: true, runs: 200 }
    }
  },
  networks: {
    localhost: {
      url: "http://127.0.0.1:8545"
    },
    // Polygon Amoy 测试网（免费Gas）
    amoy: {
      url: "https://rpc-amoy.polygon.technology/",
      accounts: [process.env.PRIVATE_KEY || "0x" + "0".repeat(64)],
      chainId: 80002
    },
    // Ethereum Sepolia 测试网
    sepolia: {
      url: `https://sepolia.infura.io/v3/${process.env.INFURA_KEY || ""}`,
      accounts: [process.env.PRIVATE_KEY || "0x" + "0".repeat(64)],
      chainId: 11155111
    }
  }
};
EOF

echo "  ✓ hardhat.config.js 已生成"
echo "  启动本地节点: npx hardhat node"
echo "  部署合约: npx hardhat run scripts/deploy.js --network localhost"

# ----------------------------------------------------------
# 完成
# ----------------------------------------------------------
echo -e "\n=================================================="
echo " ✓ 环境搭建完成！"
echo "=================================================="
echo ""
echo " 下一步操作："
echo " 1. 运行实验:     python src/aigc_zkp_system.py"
echo " 2. 生成数据集:   python src/dataset_loader.py"
echo " 3. 启动链节点:   npx hardhat node"
echo " 4. 部署合约:     npx hardhat run scripts/deploy.js --network localhost"
echo " 5. 完整实验:     python src/run_full_experiment.py"
echo ""
echo " 数据集下载："
echo " - GenImage: https://genimage-dataset.github.io/"
echo " - CIFAKE:   https://www.kaggle.com/datasets/birdy654/cifake-..."
