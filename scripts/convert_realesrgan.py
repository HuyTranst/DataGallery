import os
import urllib.request
import torch
import torch.nn as nn
import torch.nn.functional as F
import coremltools as ct

WEIGHTS_URL = "https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesr-general-x4v3.pth"
WEIGHTS_PATH = "realesr-general-x4v3.pth"
OUTPUT_MLMODEL = "DataGallery/RealESRGANx4v3.mlmodel"


class SRVGGNetCompact(nn.Module):
    def __init__(self, num_in_ch=3, num_out_ch=3, num_feat=64, num_conv=32, upscale=4):
        super().__init__()
        self.upscale = upscale
        self.body = nn.ModuleList()
        self.body.append(nn.Conv2d(num_in_ch, num_feat, 3, 1, 1))
        self.body.append(nn.PReLU(num_parameters=num_feat))
        for _ in range(num_conv):
            self.body.append(nn.Conv2d(num_feat, num_feat, 3, 1, 1))
            self.body.append(nn.PReLU(num_parameters=num_feat))
        self.body.append(nn.Conv2d(num_feat, num_out_ch * upscale * upscale, 3, 1, 1))
        self.upsampler = nn.PixelShuffle(upscale)

    def forward(self, x):
        out = x
        for layer in self.body:
            out = layer(out)
        out = self.upsampler(out)
        base = F.interpolate(x, scale_factor=self.upscale, mode="nearest")
        out = out + base
        return torch.clamp(out, 0.0, 1.0) * 255.0


def main():
    if not os.path.exists(WEIGHTS_PATH):
        print(f"Downloading {WEIGHTS_URL}...")
        urllib.request.urlretrieve(WEIGHTS_URL, WEIGHTS_PATH)

    state_dict = torch.load(WEIGHTS_PATH, map_location="cpu")
    if "params" in state_dict:
        state_dict = state_dict["params"]
    elif "params_ema" in state_dict:
        state_dict = state_dict["params_ema"]

    model = SRVGGNetCompact()
    model.load_state_dict(state_dict, strict=True)
    model.eval()

    example_input = torch.rand(1, 3, 256, 256)
    traced_model = torch.jit.trace(model, example_input)

    mlmodel = ct.convert(
        traced_model,
        convert_to="neuralnetwork",
        minimum_deployment_target=ct.target.iOS15,
        inputs=[
            ct.ImageType(
                name="input",
                shape=(1, 3, 256, 256),
                scale=1.0 / 255.0,
                color_layout=ct.colorlayout.RGB,
            )
        ],
        outputs=[
            ct.ImageType(
                name="output",
                color_layout=ct.colorlayout.RGB,
            )
        ],
    )

    os.makedirs(os.path.dirname(OUTPUT_MLMODEL), exist_ok=True)
    mlmodel.save(OUTPUT_MLMODEL)
    print(f"Saved CoreML model to {OUTPUT_MLMODEL}")


if __name__ == "__main__":
    main()
