from pathlib import Path
import torch
from torch import nn
from torch.nn import functional as F
from ultralytics import YOLOWorld
from ultralytics.nn.modules.block import MaxSigmoidAttnBlock, BNContrastiveHead, ContrastiveHead, ImagePoolingAttn

class FixedAttention(nn.Module):
    def __init__(self, old, text):
        super().__init__()
        self.ec, self.proj_conv = old.ec, old.proj_conv
        self.nh, self.hc = old.nh, old.hc
        with torch.no_grad():
            g=old.gl(text).reshape(text.shape[1],old.nh,old.hc)
        self.register_buffer('kernels',g.permute(1,0,2).contiguous().unsqueeze(-1).unsqueeze(-1))
        self.bias=old.bias
        self.scale=old.scale
    def forward(self,x,guide):
        embed=self.ec(x) if self.ec is not None else x
        # 每个注意力头独立卷积，避免 GPU 不支持的五维广播。
        scores=[F.conv2d(v,self.kernels[h]).amax(dim=1,keepdim=True)
                for h,v in enumerate(embed.split(self.hc,dim=1))]
        aw=torch.cat(scores,dim=1)/(self.hc**0.5)
        aw=(aw+self.bias[None,:,None,None]).sigmoid()*self.scale
        projected=self.proj_conv(x)
        return torch.cat([v*aw[:,h:h+1] for h,v in enumerate(projected.chunk(self.nh,dim=1))],dim=1)

class FixedContrastive(nn.Module):
    def __init__(self,old,text):
        super().__init__()
        self.norm=old.norm if isinstance(old,BNContrastiveHead) else None
        with torch.no_grad():
            weights=F.normalize(text[0],dim=-1,p=2)*old.logit_scale.exp()
        self.register_buffer('kernels',weights[:,:,None,None].contiguous())
        self.register_buffer('offset',old.bias.expand(text.shape[1]).detach().clone())
    def forward(self,x,text):
        x=self.norm(x) if self.norm is not None else F.normalize(x,dim=1,p=2)
        return F.conv2d(x,self.kernels,self.offset)

root = Path(__file__).resolve().parents[1]
m=YOLOWorld(root / 'yolo_world/yolov8s-worldv2-five-classes.pt')
net=m.model.float().eval()
text=net.txt_feats.float()
assert not any(isinstance(v,ImagePoolingAttn) for v in net.modules())
for parent in list(net.modules()):
    for name,old in list(parent.named_children()):
        if isinstance(old,MaxSigmoidAttnBlock): new=FixedAttention(old,text)
        elif isinstance(old,(BNContrastiveHead,ContrastiveHead)): new=FixedContrastive(old,text)
        else: continue
        new.eval()
        # 只检查小型特征张量上的改写误差，不运行图片检测。
        if isinstance(old,MaxSigmoidAttnBlock):
            channels=old.proj_conv.conv.in_channels
        else: channels=new.kernels.shape[1]
        sample=torch.randn(1,channels,4,4)
        with torch.no_grad():
            a,b=old(sample,text),new(sample,text)
            error=(a-b).abs().max().item()
            torch.testing.assert_close(a,b,atol=2e-5,rtol=2e-5)
        print(name,type(old).__name__,'max_error',error,flush=True)
        setattr(parent,name,new)
# 使用独立文件名，避免手机复用上一次模型的缓存。
m.model.pt_path=str(root / 'yolo_world/worldv2_five_gpu.pt')
print(m.export(format='litert',imgsz=640,batch=1,quantize='w8a32',device='cpu'),flush=True)
