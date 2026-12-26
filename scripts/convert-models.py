#!/usr/bin/env python3
"""Converts MediaPipe's face detection, landmark, and expression models from TFLite to Core ML.

The results are checked in, so this only needs to run again if the models change:

  python3 -m venv .build/convert
  .build/convert/bin/pip install coremltools numpy tflite ai-edge-litert
  .build/convert/bin/python scripts/convert-models.py path/to/face_landmarker.task

The .task file comes from https://huggingface.co/litert-community/MediaPipe-FaceLandmarker.
Every conversion is compared with the original model before it is saved.
"""
import pathlib
import shutil
import sys
import zipfile

import coremltools as ct
import numpy as np
import tflite
from ai_edge_litert.interpreter import Interpreter
from coremltools.converters.mil import Builder as mb

OUTPUT = pathlib.Path(__file__).resolve().parent.parent / "Wrinklerase/Resources"
LICENSE = "Apache License 2.0. Copyright The MediaPipe Authors."
OP_NAMES = {value: name for name, value in vars(tflite.BuiltinOperator).items() if isinstance(value, int)}
DTYPES = {
    tflite.TensorType.FLOAT32: np.float32,
    tflite.TensorType.FLOAT16: np.float16,
    tflite.TensorType.INT32: np.int32,
}


class Converter:
    """Rebuilds a TFLite graph with Core ML operations.

    With `channels_first`, four-dimensional tensors are kept as NCHW throughout,
    which suits a purely convolutional network. Otherwise tensors keep their
    TFLite layout, and only convolutions are transposed.
    """

    def __init__(self, data, channels_first):
        self.model = tflite.Model.GetRootAsModel(data, 0)
        self.graph = self.model.Subgraphs(0)
        self.channels_first = channels_first
        self.values = {}

    def shape(self, index):
        tensor = self.graph.Tensors(index)
        return [int(size) for size in tensor.ShapeAsNumpy()] if tensor.ShapeLength() else []

    def constant(self, index):
        """A tensor stored in the file, or None if it is computed."""
        tensor = self.graph.Tensors(index)
        buffer = self.model.Buffers(tensor.Buffer())
        if not buffer.DataLength():
            return None
        return np.frombuffer(buffer.DataAsNumpy().tobytes(), DTYPES[tensor.Type()]).reshape(self.shape(index))

    def static(self, index):
        value = self.values.get(index)
        return value if isinstance(value, np.ndarray) else self.constant(index)

    def value(self, index):
        if index in self.values and not isinstance(self.values[index], np.ndarray):
            return self.values[index]
        value = self.static(index)
        if value.dtype == np.float16:
            value = value.astype(np.float32)
        if self.channels_first and value.ndim == 4:
            value = value.transpose(0, 3, 1, 2)
        return value

    def run(self, *inputs):
        for position, value in enumerate(inputs):
            self.values[self.graph.Inputs(position)] = value
        for position in range(self.graph.OperatorsLength()):
            operator = self.graph.Operators(position)
            code = self.model.OperatorCodes(operator.OpcodeIndex())
            name = OP_NAMES[max(code.BuiltinCode(), code.DeprecatedBuiltinCode())]
            handler = getattr(self, name.lower(), None)
            if handler is None:
                sys.exit(f"error: unsupported operation {name}")
            self.values[operator.Outputs(0)] = handler(operator, [int(i) for i in operator.InputsAsNumpy()])
        return [self.values[self.graph.Outputs(i)] for i in range(self.graph.OutputsLength())]

    def options(self, operator, kind):
        options, table = getattr(tflite, kind)(), operator.BuiltinOptions()
        options.Init(table.Bytes, table.Pos)
        return options

    def activate(self, value, function):
        if function == tflite.ActivationFunctionType.RELU:
            return mb.relu(x=value)
        assert function == tflite.ActivationFunctionType.NONE
        return value

    def axis(self, axis, rank):
        axis = axis % rank
        return {0: 0, 1: 2, 2: 3, 3: 1}[axis] if self.channels_first and rank == 4 else axis

    def padding(self, value):
        return "same" if value == tflite.Padding.SAME else "valid"

    # Convolutions

    def convolve(self, inputs, weight, options, groups):
        x = self.value(inputs[0])
        if not self.channels_first:
            x = mb.transpose(x=x, perm=[0, 3, 1, 2])
        bias = self.static(inputs[2]).astype(np.float32)
        result = mb.conv(
            x=x, weight=weight.astype(np.float32), bias=bias, groups=groups,
            strides=[options.StrideH(), options.StrideW()], pad_type=self.padding(options.Padding()),
            dilations=[options.DilationHFactor(), options.DilationWFactor()])
        if not self.channels_first:
            result = mb.transpose(x=result, perm=[0, 2, 3, 1])
        return self.activate(result, options.FusedActivationFunction())

    def conv_2d(self, operator, inputs):
        options = self.options(operator, "Conv2DOptions")
        return self.convolve(inputs, self.static(inputs[1]).transpose(0, 3, 1, 2), options, 1)

    def depthwise_conv_2d(self, operator, inputs):
        options = self.options(operator, "DepthwiseConv2DOptions")
        assert options.DepthMultiplier() == 1
        weight = self.static(inputs[1]).transpose(3, 0, 1, 2)
        return self.convolve(inputs, weight, options, weight.shape[0])

    def max_pool_2d(self, operator, inputs):
        assert self.channels_first
        options = self.options(operator, "Pool2DOptions")
        return mb.max_pool(
            x=self.value(inputs[0]), kernel_sizes=[options.FilterHeight(), options.FilterWidth()],
            strides=[options.StrideH(), options.StrideW()], pad_type=self.padding(options.Padding()))

    def relu(self, operator, inputs): return mb.relu(x=self.value(inputs[0]))

    def prelu(self, operator, inputs):
        assert self.channels_first
        alpha = self.static(inputs[1]).astype(np.float32)
        assert alpha.shape[:-1] == (1, 1)
        return mb.prelu(x=self.value(inputs[0]), alpha=alpha.reshape(-1))

    # Shapes

    def dequantize(self, operator, inputs):
        return self.static(inputs[0]).astype(np.float32)

    def pad(self, operator, inputs):
        amounts = self.static(inputs[1])
        if self.channels_first and len(amounts) == 4:
            amounts = amounts[[0, 3, 1, 2]]
        return mb.pad(x=self.value(inputs[0]), pad=amounts.reshape(-1), mode="constant", constant_val=0.0)

    def reshape(self, operator, inputs):
        x = self.value(inputs[0])
        if self.channels_first and len(self.shape(inputs[0])) == 4:
            x = mb.transpose(x=x, perm=[0, 2, 3, 1])
        shape = self.shape(operator.Outputs(0))
        assert not self.channels_first or len(shape) < 4
        return mb.reshape(x=x, shape=shape)

    def transpose(self, operator, inputs):
        assert not self.channels_first
        return mb.transpose(x=self.value(inputs[0]), perm=self.static(inputs[1]))

    def concatenation(self, operator, inputs):
        options = self.options(operator, "ConcatenationOptions")
        values = [self.value(index) for index in inputs]
        return mb.concat(values=values, axis=self.axis(options.Axis(), len(self.shape(inputs[0]))))

    def strided_slice(self, operator, inputs):
        assert not self.channels_first
        options = self.options(operator, "StridedSliceOptions")
        assert not options.EllipsisMask() and not options.NewAxisMask()
        rank = len(self.shape(inputs[0]))
        mask = lambda bits: [bool(bits >> axis & 1) for axis in range(rank)]
        begin, end, stride = (self.static(index) for index in inputs[1:4])
        return mb.slice_by_index(
            x=self.value(inputs[0]), begin=begin, end=end, stride=stride, begin_mask=mask(options.BeginMask()),
            end_mask=mask(options.EndMask()), squeeze_mask=mask(options.ShrinkAxisMask()))

    # Arithmetic

    def binary(self, operator, inputs, function, kind):
        result = function(x=self.value(inputs[0]), y=self.value(inputs[1]))
        return self.activate(result, self.options(operator, kind).FusedActivationFunction())

    def add(self, operator, inputs): return self.binary(operator, inputs, mb.add, "AddOptions")
    def sub(self, operator, inputs): return self.binary(operator, inputs, mb.sub, "SubOptions")
    def mul(self, operator, inputs): return self.binary(operator, inputs, mb.mul, "MulOptions")
    def div(self, operator, inputs): return self.binary(operator, inputs, mb.real_div, "DivOptions")

    def reduce(self, operator, inputs, function):
        axes = [self.axis(int(axis), len(self.shape(inputs[0]))) for axis in self.static(inputs[1]).reshape(-1)]
        keep = self.options(operator, "ReducerOptions").KeepDims()
        return function(x=self.value(inputs[0]), axes=axes, keep_dims=bool(keep))

    def mean(self, operator, inputs): return self.reduce(operator, inputs, mb.reduce_mean)
    def sum(self, operator, inputs): return self.reduce(operator, inputs, mb.reduce_sum)
    def sqrt(self, operator, inputs): return mb.sqrt(x=self.value(inputs[0]))
    def rsqrt(self, operator, inputs): return mb.rsqrt(x=self.value(inputs[0]), epsilon=0.0)
    def neg(self, operator, inputs): return mb.mul(x=self.value(inputs[0]), y=-1.0)
    def logistic(self, operator, inputs): return mb.sigmoid(x=self.value(inputs[0]))

    def squared_difference(self, operator, inputs):
        difference = mb.sub(x=self.value(inputs[0]), y=self.value(inputs[1]))
        return mb.mul(x=difference, y=difference)


def original_outputs(data, value):
    interpreter = Interpreter(model_content=data)
    interpreter.allocate_tensors()
    interpreter.set_tensor(interpreter.get_input_details()[0]["index"], value)
    interpreter.invoke()
    return [interpreter.get_tensor(output["index"]).reshape(-1) for output in interpreter.get_output_details()]


def save(model, name, description):
    model.short_description = description
    model.author = "Google"
    model.license = LICENSE
    path = OUTPUT / f"{name}.mlpackage"
    shutil.rmtree(path, ignore_errors=True)
    model.save(str(path))
    print(f"wrote {path.relative_to(OUTPUT.parent.parent)}")


def compare(name, expected, actual, tolerance):
    error = float(np.abs(expected - actual).max())
    print(f"  {name}: largest difference {error:.5f} (limit {tolerance})")
    if not error <= tolerance:
        sys.exit("error: the converted model doesn't match the original")


def convert_detector(data):
    """A 128x128 image to 896 candidate faces, as offsets from anchors in pixels, and their probabilities."""
    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 3, 128, 128))], opset_version=ct.target.macOS14)
    def program(image):
        boxes, scores = Converter(data, channels_first=True).run(image)
        return (mb.reshape(x=boxes, shape=[896, 16], name="boxes"),
                mb.sigmoid(x=mb.reshape(x=scores, shape=[896]), name="scores"))

    model = ct.convert(
        program, minimum_deployment_target=ct.target.macOS14, compute_precision=ct.precision.FLOAT16,
        inputs=[ct.ImageType(name="image", shape=(1, 3, 128, 128), scale=1 / 127.5, bias=[-1, -1, -1])],
        outputs=[ct.TensorType(name="boxes", dtype=np.float32), ct.TensorType(name="scores", dtype=np.float32)])

    from PIL import Image
    pixels = np.random.default_rng(0).integers(0, 256, (8, 8, 3), np.uint8).repeat(16, 0).repeat(16, 1)
    boxes, scores = original_outputs(data, pixels[None].astype(np.float32) / 127.5 - 1)
    actual = model.predict({"image": Image.fromarray(pixels)})
    compare("boxes (pixels)", boxes, actual["boxes"].reshape(-1), 1)
    compare("scores", 1 / (1 + np.exp(-scores)), actual["scores"], 0.02)
    save(model, "FaceDetector", "Finds faces in an image.")


def convert_landmarks(data):
    """An upright 256x256 crop of a face to 478 points in crop pixels, and the probability that it is a face."""
    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 3, 256, 256))], opset_version=ct.target.macOS14)
    def program(image):
        outputs = Converter(data, channels_first=True).run(image)
        return (mb.reshape(x=outputs[0], shape=[478, 3], name="landmarks"),
                mb.sigmoid(x=mb.reshape(x=outputs[1], shape=[1]), name="presence"))

    model = ct.convert(
        program, minimum_deployment_target=ct.target.macOS14, compute_precision=ct.precision.FLOAT16,
        inputs=[ct.ImageType(name="image", shape=(1, 3, 256, 256), scale=1 / 255)],
        outputs=[ct.TensorType(name="landmarks", dtype=np.float32), ct.TensorType(name="presence", dtype=np.float32)])

    from PIL import Image
    pixels = np.random.default_rng(0).integers(0, 256, (16, 16, 3), np.uint8).repeat(16, 0).repeat(16, 1)
    expected = original_outputs(data, pixels[None].astype(np.float32) / 255)
    actual = model.predict({"image": Image.fromarray(pixels)})
    compare("landmarks (pixels)", expected[0], actual["landmarks"].reshape(-1), 1.5)
    compare("presence", 1 / (1 + np.exp(-expected[1])), actual["presence"].reshape(-1), 0.02)
    save(model, "FaceLandmarks", "Finds 478 points on a face.")


def convert_expressions(data):
    """146 of the points, in image pixels, to 52 expression scores."""
    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 146, 2))], opset_version=ct.target.macOS14)
    def program(points):
        outputs = Converter(data, channels_first=False).run(points)
        return mb.reshape(x=outputs[0], shape=[52], name="scores")

    # Squared pixel distances overflow 16-bit floats.
    model = ct.convert(
        program, minimum_deployment_target=ct.target.macOS14, compute_precision=ct.precision.FLOAT32,
        inputs=[ct.TensorType(name="points", shape=(1, 146, 2), dtype=np.float32)],
        outputs=[ct.TensorType(name="scores", dtype=np.float32)])

    points = np.random.default_rng(0).uniform(400, 900, (1, 146, 2)).astype(np.float32)
    compare("scores", original_outputs(data, points)[0], model.predict({"points": points})["scores"], 0.001)
    save(model, "FaceExpressions", "Scores 52 facial expressions from points on a face.")


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    with zipfile.ZipFile(sys.argv[1]) as task:
        convert_detector(task.read("face_detector.tflite"))
        convert_landmarks(task.read("face_landmarks_detector.tflite"))
        convert_expressions(task.read("face_blendshapes.tflite"))


main()
