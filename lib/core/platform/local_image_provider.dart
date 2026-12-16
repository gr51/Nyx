// 将本地文件路径转换为图片提供器，集中封装文件图片访问。
import 'dart:io';

import 'package:flutter/painting.dart';

ImageProvider<Object> localImageProvider(String path) => FileImage(File(path));
