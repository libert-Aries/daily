"""
数据集处理脚本
支持：GenImage、FakeImageDataset（CIFAKE）、自建数据集

数据集获取方式（详见注释）
"""

import os
import json
import random
import hashlib
import csv
from pathlib import Path
from typing import List, Dict, Tuple
from dataclasses import dataclass

try:
    from PIL import Image
    import imagehash
    import numpy as np
    HAS_PIL = True
except ImportError:
    HAS_PIL = False


@dataclass
class ImageRecord:
    """图像记录"""
    image_id: str
    file_path: str
    prompt: str
    model_name: str
    model_id: int
    is_real: bool
    source_dataset: str


# ============================================================
# 数据集1: GenImage（推荐！133万AI生成图像）
# ============================================================
class GenImageDataset:
    """
    GenImage 数据集处理器
    
    【获取方式】
    1. 访问官方主页: https://genimage-dataset.github.io/
    2. GitHub: https://github.com/GenImage-Dataset/GenImage
    3. 下载（百度网盘）:
       https://pan.baidu.com/s/1i0OFqYN5i6oFAxeK6bIwRQ
       提取码：在GitHub README中
    4. 论文: arXiv:2306.08571
    
    【数据集结构】
    GenImage/
    ├── imagenet_ai_0419_biggan/     # BigGAN生成
    ├── imagenet_ai_0424_sdv5/       # SD v5生成
    ├── imagenet_ai_0424_wukong/     # Wukong生成
    ├── imagenet_ai_0508_adm/        # ADM生成
    ├── imagenet_ai_0508_glide/      # GLIDE生成
    ├── imagenet_ai_0508_midjourney/ # Midjourney生成
    ├── imagenet_ai_0508_vqdm/       # VQDM生成
    ├── imagenet_ai_0508_wukong/     # Wukong生成
    └── imagenet_real/               # ImageNet真实图像
    
    每个子文件夹结构：
    - train/class_xxx/*.jpg
    - val/class_xxx/*.jpg
    
    【实验用子集建议】
    - 快速验证: 每类取1000张 = 9000张
    - 完整实验: 每类取10000张 = 90000张
    """
    
    MODEL_MAP = {
        "biggan": 0, "sdv5": 1, "wukong": 2,
        "adm": 3, "glide": 4, "midjourney": 5,
        "vqdm": 6, "real": -1
    }
    
    SAMPLE_PROMPTS = {
        # GenImage使用ImageNet类别标签作为prompt
        "sdv5": "A photo of a {class_name}, high quality, detailed",
        "midjourney": "{class_name}, photorealistic, 4k, award winning photo",
        "adm": "A {class_name} in natural setting",
        "glide": "Picture of {class_name}",
    }
    
    def __init__(self, root_dir: str, split: str = "train"):
        self.root_dir = Path(root_dir)
        self.split = split
        self.records: List[ImageRecord] = []
    
    def load_subset(self, max_per_class: int = 100, 
                    models: List[str] = None) -> List[ImageRecord]:
        """
        加载数据集子集
        
        Args:
            max_per_class: 每个生成器类别最多加载图像数
            models: 指定生成器列表，None表示全部
        """
        if models is None:
            models = list(self.MODEL_MAP.keys())
        
        records = []
        
        for model_key in models:
            # 查找匹配目录
            matching_dirs = [d for d in self.root_dir.iterdir() 
                           if d.is_dir() and model_key in d.name.lower()]
            
            if not matching_dirs:
                print(f"  [SKIP] 未找到 {model_key} 的数据目录")
                continue
            
            model_dir = matching_dirs[0] / self.split
            if not model_dir.exists():
                model_dir = matching_dirs[0]
            
            count = 0
            for class_dir in sorted(model_dir.iterdir()):
                if not class_dir.is_dir():
                    continue
                class_name = class_dir.name.replace("_", " ")
                
                for img_file in sorted(class_dir.glob("*.jpg"))[:max_per_class//10 + 1]:
                    prompt = self.SAMPLE_PROMPTS.get(
                        model_key, 
                        f"A photo of {class_name}"
                    ).format(class_name=class_name)
                    
                    record = ImageRecord(
                        image_id=f"{model_key}_{img_file.stem}",
                        file_path=str(img_file),
                        prompt=prompt,
                        model_name=model_key,
                        model_id=self.MODEL_MAP.get(model_key, 0),
                        is_real=(model_key == "real"),
                        source_dataset="GenImage"
                    )
                    records.append(record)
                    count += 1
                    
                    if count >= max_per_class:
                        break
                if count >= max_per_class:
                    break
            
            print(f"  加载 {model_key}: {count} 张图像")
        
        self.records = records
        return records
    
    def generate_mock_dataset(self, n_samples: int = 200) -> List[ImageRecord]:
        """
        当GenImage未下载时，生成模拟数据集用于验证代码逻辑
        """
        print(f"\n[MOCK] 生成模拟数据集 ({n_samples}条)")
        print("  (实际实验请下载GenImage: https://genimage-dataset.github.io/)")
        
        models = ["biggan", "sdv5", "midjourney", "adm", "glide", "real"]
        prompts = [
            "a golden retriever puppy playing in grass",
            "mountain landscape at sunrise, dramatic lighting",
            "portrait of elderly man with beard, studio photo",
            "red sports car on highway, motion blur",
            "fresh vegetables on wooden table, food photography",
            "abstract digital art, colorful geometric shapes",
            "underwater scene with tropical fish and coral",
            "city street at night, rain reflections, neon lights",
        ]
        
        os.makedirs("data/mock_images", exist_ok=True)
        records = []
        
        for i in range(n_samples):
            model_key = models[i % len(models)]
            prompt = prompts[i % len(prompts)]
            img_path = f"data/mock_images/mock_{i:04d}.jpg"
            
            if HAS_PIL and not os.path.exists(img_path):
                arr = np.random.randint(0, 255, (64, 64, 3), dtype=np.uint8)
                Image.fromarray(arr).save(img_path)
            
            records.append(ImageRecord(
                image_id=f"mock_{i:04d}",
                file_path=img_path,
                prompt=prompt,
                model_name=model_key,
                model_id=["biggan","sdv5","midjourney","adm","glide"].index(model_key) 
                          if model_key != "real" else -1,
                is_real=(model_key == "real"),
                source_dataset="mock"
            ))
        
        self.records = records
        return records


# ============================================================
# 数据集2: CIFAKE（推荐，小而精）
# ============================================================
class CIFAKEDataset:
    """
    CIFAKE 数据集处理器
    
    【获取方式】
    1. Kaggle: https://www.kaggle.com/datasets/birdy654/cifake-real-and-ai-generated-synthetic-images
       注册Kaggle后 → kaggle datasets download birdy654/cifake-...
    2. 规模: 12万张 (6万真实CIFAR-10 + 6万SD生成)
    3. 特点: 小文件(32×32), 快速实验验证
    
    【目录结构】
    CIFAKE/
    ├── train/
    │   ├── REAL/    # 60000张 (来自CIFAR-10)
    │   └── FAKE/    # 60000张 (SD v1.4生成)
    └── test/
        ├── REAL/    # 10000张
        └── FAKE/    # 10000张
    
    【实验建议】
    - 用于快速验证ZKP承诺逻辑
    - 每类取1000张 = 2000张，几分钟内跑完
    """
    
    def __init__(self, root_dir: str):
        self.root_dir = Path(root_dir)
    
    def load(self, split: str = "test", max_samples: int = 1000) -> List[ImageRecord]:
        records = []
        split_dir = self.root_dir / split
        
        if not split_dir.exists():
            print(f"  [SKIP] CIFAKE目录不存在: {split_dir}")
            return []
        
        for label in ["REAL", "FAKE"]:
            label_dir = split_dir / label
            is_real = (label == "REAL")
            
            for i, img_file in enumerate(sorted(label_dir.glob("*.jpg"))):
                if i >= max_samples:
                    break
                records.append(ImageRecord(
                    image_id=f"cifake_{label}_{img_file.stem}",
                    file_path=str(img_file),
                    prompt=f"CIFAR-10 class image, {'real photo' if is_real else 'AI generated by Stable Diffusion v1.4'}",
                    model_name="real" if is_real else "stable-diffusion-v1-4",
                    model_id=-1 if is_real else 0,
                    is_real=is_real,
                    source_dataset="CIFAKE"
                ))
        
        return records


# ============================================================
# 数据集3: 自建小规模数据集（零门槛）
# ============================================================
class SelfBuiltDataset:
    """
    使用Stable Diffusion自建数据集
    适合本地运行，完全可控，适合论文实验
    
    【安装依赖】
    pip install diffusers transformers accelerate torch
    
    【生成脚本】（见下方 generate_with_sd() 函数）
    
    【数据集规模建议（按设备）】
    - CPU only:      50-100张 (验证逻辑)
    - GPU (8G显存):  500-1000张 (完整实验)
    - GPU (24G显存): 5000+张 (大规模实验)
    """
    
    EXPERIMENT_PROMPTS = [
        # 人像类
        ("portrait of young woman, studio lighting, detailed face", 0),
        ("headshot of elderly man with glasses, professional photo", 0),
        # 风景类
        ("sunset over ocean, golden hour, photorealistic", 0),
        ("mountain valley with snow, aerial photography, 4k", 0),
        # 动物类
        ("golden retriever puppy playing, grass background, cute", 0),
        ("cat sitting on windowsill, soft light, portrait", 0),
        # 建筑类
        ("modern glass skyscraper, blue sky, architectural photo", 0),
        ("ancient stone temple in jungle, atmospheric, dramatic", 0),
        # 物品类
        ("fresh red apple on wooden table, food photography", 0),
        ("vintage camera on desk, product photography", 0),
    ]
    
    def generate_with_sd(self, output_dir: str = "data/self_built",
                         n_per_prompt: int = 5,
                         model_name: str = "runwayml/stable-diffusion-v1-5"):
        """
        使用Stable Diffusion生成实验数据集
        
        实际调用代码：
        """
        print(f"\n[SD生成] 开始生成数据集")
        print(f"  模型: {model_name}")
        print(f"  每个Prompt生成: {n_per_prompt}张")
        print(f"  总计: {len(self.EXPERIMENT_PROMPTS) * n_per_prompt}张")
        
        generation_code = '''
# ============================================================
# 真实SD生成代码（需要GPU + 安装diffusers）
# ============================================================
from diffusers import StableDiffusionPipeline
import torch, os, json

output_dir = "data/self_built"
os.makedirs(output_dir, exist_ok=True)

# 加载模型
pipe = StableDiffusionPipeline.from_pretrained(
    "runwayml/stable-diffusion-v1-5",
    torch_dtype=torch.float16  # 半精度节省显存
)
pipe = pipe.to("cuda")

metadata = []
prompts = [
    "portrait of young woman, studio lighting, detailed face",
    "sunset over ocean, golden hour, photorealistic",
    "golden retriever puppy playing in grass",
    # ... 更多prompt
]

for prompt_idx, prompt in enumerate(prompts):
    for seed_idx in range(5):  # 每个prompt生成5张
        seed = 1000 + prompt_idx * 10 + seed_idx
        generator = torch.Generator("cuda").manual_seed(seed)
        
        image = pipe(
            prompt,
            num_inference_steps=50,  # 50步，质量与速度平衡
            guidance_scale=7.5,
            generator=generator
        ).images[0]
        
        filename = f"sd_{prompt_idx:03d}_{seed_idx:02d}.jpg"
        filepath = os.path.join(output_dir, filename)
        image.save(filepath)
        
        # 记录生成参数（关键！用于ZKP实验）
        metadata.append({
            "file": filename,
            "prompt": prompt,      # 用于生成ZKP承诺
            "seed": seed,          # 用于生成ZKP承诺
            "model": "stable-diffusion-v1-5",
            "model_id": 0,
            "steps": 50,
            "guidance_scale": 7.5,
        })
        print(f"  生成: {filename}")

# 保存元数据（用于ZKP实验输入）
with open(os.path.join(output_dir, "metadata.json"), "w") as f:
    json.dump(metadata, f, indent=2)

print(f"\\n生成完成！元数据保存到 {output_dir}/metadata.json")
'''
        
        # 保存生成代码到文件
        os.makedirs(output_dir, exist_ok=True)
        with open(os.path.join(output_dir, "generate_images.py"), "w") as f:
            f.write(generation_code)
        
        print(f"\n  [✓] 生成脚本已保存到: {output_dir}/generate_images.py")
        print(f"  执行: python {output_dir}/generate_images.py")
        
        # 同时生成CSV元数据模板
        with open(os.path.join(output_dir, "metadata_template.csv"), "w", newline="") as f:
            writer = csv.writer(f)
            writer.writerow(["file", "prompt", "seed", "model_id", "model_name"])
            for i, (prompt, model_id) in enumerate(self.EXPERIMENT_PROMPTS):
                for j in range(n_per_prompt):
                    writer.writerow([
                        f"img_{i:03d}_{j:02d}.jpg",
                        prompt,
                        1000 + i * 10 + j,
                        model_id,
                        "stable-diffusion-v1-5"
                    ])
        
        print(f"  [✓] 元数据模板: {output_dir}/metadata_template.csv")


# ============================================================
# 数据集加载统一接口
# ============================================================

def load_dataset(dataset_type: str, root_dir: str = None,
                 max_samples: int = 200) -> List[ImageRecord]:
    """
    统一数据集加载接口
    
    Args:
        dataset_type: 'genimage' | 'cifake' | 'selfbuilt' | 'mock'
        root_dir: 数据集根目录
        max_samples: 最大样本数
    """
    print(f"\n[数据集] 加载 {dataset_type.upper()}")
    
    if dataset_type == "mock":
        ds = GenImageDataset(root_dir or ".", "train")
        return ds.generate_mock_dataset(max_samples)
    
    elif dataset_type == "genimage":
        if not root_dir or not os.path.exists(root_dir):
            print(f"  [WARNING] GenImage目录不存在，使用mock模式")
            print(f"  下载地址: https://genimage-dataset.github.io/")
            ds = GenImageDataset(".", "train")
            return ds.generate_mock_dataset(max_samples)
        
        ds = GenImageDataset(root_dir, "val")
        return ds.load_subset(max_per_class=max_samples // 8)
    
    elif dataset_type == "cifake":
        if not root_dir or not os.path.exists(root_dir):
            print(f"  [WARNING] CIFAKE目录不存在，使用mock模式")
            print(f"  下载: kaggle datasets download birdy654/cifake-...")
            ds = GenImageDataset(".", "train")
            return ds.generate_mock_dataset(max_samples)
        
        ds = CIFAKEDataset(root_dir)
        return ds.load("test", max_samples // 2)
    
    elif dataset_type == "selfbuilt":
        metadata_path = os.path.join(root_dir or "data/self_built", "metadata.json")
        if not os.path.exists(metadata_path):
            print(f"  [INFO] 未找到metadata.json，先运行generate_images.py")
            sb = SelfBuiltDataset()
            sb.generate_with_sd(root_dir or "data/self_built")
            ds = GenImageDataset(".", "train")
            return ds.generate_mock_dataset(max_samples)
        
        with open(metadata_path) as f:
            meta = json.load(f)
        
        records = []
        for item in meta[:max_samples]:
            fpath = os.path.join(root_dir or "data/self_built", item["file"])
            records.append(ImageRecord(
                image_id=item["file"],
                file_path=fpath,
                prompt=item["prompt"],
                model_name=item.get("model", "unknown"),
                model_id=item.get("model_id", 0),
                is_real=False,
                source_dataset="selfbuilt"
            ))
        return records
    
    else:
        raise ValueError(f"不支持的数据集类型: {dataset_type}")


if __name__ == "__main__":
    # 测试mock数据集
    records = load_dataset("mock", max_samples=50)
    print(f"\n加载完成: {len(records)} 条记录")
    print(f"示例: {records[0]}")
    
    # 生成自建数据集脚本
    sb = SelfBuiltDataset()
    sb.generate_with_sd()
