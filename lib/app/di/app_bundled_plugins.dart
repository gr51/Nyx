// 保存预装 TPG 工件摘要和清单，由 tool/pack_bundled_plugins.py 生成。
import 'dart:convert';

import 'package:nyx/features/plugins/data/services/plugin_manifest_codec.dart';
import 'package:nyx/features/plugins/domain/models/bundled_plugin_catalog.dart';

final appBundledPlugins = BundledPluginCatalog(entries: [
  BundledPluginEntry(
    manifest: PluginManifestCodec.decode(utf8.encode(
r'''{
  "schemaVersion": 1,
  "abiVersion": 2,
  "id": "nyx-tavern-format",
  "name": "酒馆格式",
  "version": "1.0.0",
  "minAppVersion": "1.0.0",
  "entry": "index.js",
  "capabilities": [
    "chat.read",
    "ui.render"
  ],
  "contributions": {
    "sessionAutoStart": true,
    "applicationImportEntry": "application_import.js",
    "slots": [
      "pluginSettings"
    ],
    "settingsSchema": [
      {
        "key": "exportUserName",
        "label": "导出的用户署名",
        "type": "text",
        "defaultValue": ""
      },
      {
        "key": "exportCharacterName",
        "label": "导出的角色署名",
        "type": "text",
        "defaultValue": ""
      }
    ],
    "permissions": [
      "chat.read",
      "ui.render"
    ],
    "dependencies": {}
  }
}''',
    )),
    digest: '41b5b6bb6d12d0e77d92dfbae820c75ff7b61949cbbcd3162b5790a248d34b64',
    assetPath: 'assets/plugins/bundled/nyx-tavern-format.tpg',
    summary: r'''导入酒馆角色卡、预设、世界书、正则和快捷短语，导入与导出酒馆聊天记录。''',
    previousDigests: {'30cb419a44300dda2d8e2d87f9812990fcbbbf1589bbb3210984b7cac543aa5b', '1d419717ae17fbc2623a733106629e2ed88a32c035f7b2689b1a41e2bcc373b0', '4db4f4b53a0f136ddbcdb7560a40c4b210fe12da3991f88ea50eb691d6b932a2', 'b18d683a1184ab285c6503ade5cd5b03aaa80bbc9588472c196fcc11ca1bfd0c', '491d932dd983db82a195f86da398470a986bee3a803787b3de939eb6999b3c1b', '6120d2d22e2b37581c6a8d7e0442be93756e054df86a18ba3dd2b06eed54fac9', '24629b4cac71803d7979114643e66401503ab2d44c117ac83e2fbb2f4be2cfa7', 'b61d3d14b4fa4601f2429f039b4b5864a22d2dd6a108fb6ec6fd1aae492f61f3', 'aa889fcb32838c33ead3841afa3eec79d00533adf861915e8d4d686732457441', '2d3fbe25be6ff682c839a191c8b303d09cac005e88587812891746005bf62419', 'ab0736c8da073f3631f4898040eaa58c00a4f580322991392797a5261a8a12d8', '9af0d7781990f5314d66671f16a1f4d79f40e19f7413a7c7cbf1ac82615761ba', '245ee3ddc4436e8b3f3fc7cf1ac4b4b096c7f00e2323630ce791fd4203c8961a', '78e9414a8525513ab851f9cbc6f5c3bfd544bee9b008296e224c585330a7930c', '55cb6c7daab266c89e61f4d6db8cd80193b7488fbf548b1fba85daf44122da2d', '231f75ba357501c207059a801ba8aeb43f355026d35823b6d71da5ec81c9a8dc', 'cace6799151eca93f86fc5a83ebeccb652c56ea42654b20cbfd591d59916999a', '821ff5d7d009cbc54d7603f9fb358cc573d62f1ae8f9d0f890bc1b5510f88ae6'},
  ),
  BundledPluginEntry(
    manifest: PluginManifestCodec.decode(utf8.encode(
r'''{
  "schemaVersion": 1,
  "abiVersion": 2,
  "id": "nyx-tavern-helper",
  "name": "酒馆助手",
  "version": "1.0.0",
  "minAppVersion": "1.0.0",
  "entry": "index.js",
  "capabilities": [
    "ui.render",
    "chat.read",
    "chat.write",
    "chat.generate",
    "variables.read",
    "variables.write",
    "resources.read",
    "resources.write",
    "files.read",
    "storage.local",
    "prompt.read",
    "prompt.write"
  ],
  "contributions": {
    "sessionAutoStart": true,
    "slots": [
      "pluginSettings"
    ],
    "settingsSchema": [
      {
        "key": "semanticsTakeover",
        "label": "由酒馆助手接管世界书与正则",
        "type": "toggle",
        "defaultValue": true
      },
      {
        "key": "worldbookScanDepth",
        "label": "世界书扫描消息数",
        "type": "number",
        "defaultValue": 2,
        "min": 0,
        "max": 1000
      },
      {
        "key": "worldbookBudget",
        "label": "世界书字符预算",
        "type": "number",
        "defaultValue": 32768,
        "min": 0,
        "max": 65536
      },
      {
        "key": "worldbookTokenBudget",
        "label": "世界书 token 预算",
        "type": "number",
        "defaultValue": 8192,
        "min": 0,
        "max": 65536
      },
      {
        "key": "worldbookRecursive",
        "label": "递归激活世界书",
        "type": "toggle",
        "defaultValue": true
      },
      {
        "key": "worldbookMaxRecursionDepth",
        "label": "世界书最大递归层数",
        "type": "number",
        "defaultValue": 8,
        "min": 0,
        "max": 32
      }
    ],
    "permissions": [
      "chat.read",
      "chat.write",
      "chat.generate",
      "variables.read",
      "variables.write",
      "resources.read",
      "resources.write",
      "files.read",
      "storage.local"
    ]
  }
}''',
    )),
    digest: '2b346075f150282183e0db0db882aaffd6f285ab21e067dc64f1137155f334fc',
    assetPath: 'assets/plugins/bundled/nyx-tavern-helper.tpg',
    summary: r'''酒馆脚本与消息视图，提供持久变量、原始导入、正则和显示处理的公开 SDK 适配。''',
    previousDigests: {'7abaacc8fab3d611d61c9e5cd9ac1071591c12546fb155c369f6ac0a14946fee', 'add40e959e82c75edf81dcb7eaf8018c715d8927cf230a5929b40424e32d84e9', '4fd5e52651850d98ad03bf46a1eaf5b201fc5fc092dfd25192e59d3e4a03eaad', '22e33609df23b7a65c127c079c637faf8b4db6cda642764e961ae7d597d77dc9', 'ab5418137f70eb500051e27020b1e80f3503fb4969e824009ee75e3f322c703f', '8b04291b2086d310427994774c5dcdb2b7c25fbab515a8a58f743092e0dea922', '7062a8ae1d595ec91b06e41855a3cf48dc26be8a1a499f2eecc315e6f5a217f1', '9ab4db12ffe8c5bab035b59dab200075a4f281ac0a932b4300c57ed1a6510a41', 'bf68353dd1b68dc02cb5c11bbe412de049d61c7752e6d14b602122430d4848ac', '91d279ffda530675c395aee0b572b0145e55ca0edb0d3997c0a48b250458d3c6', '19c73751fc63f87396ebf75baddb1e5caec996d7120ec0264bd6e8461dff24db', '94343541b84a3269ff1e9bb4968f56121b7e33c5b0435862d2f202535fff1712', '7f459c6239632109f7d8f8342d69be58c03da807c6c4e15e7309a3bcd4d1e64d', '9a8739c696b89f0d29394d865272daefeeee0754c0a68e1c75cf108518978de1', '60390fb7fb58674d49cb00cec71a3dd58e58cd10aec7928a529b6871e8e7abbc', '10a2c835e05c2be6bfe40c4abed475221bd371cacfc8cf0feda369450fe0a87d', 'b0123382e0c9cae2932e93fd5c66c1bee99f7d56f2c7b806b5846e38ba76477f', '6576b12998265fc8d36245a64bfeff21255b881232eb8d3f3ef7fd2dd17e6d98', 'b23f12793e136d71d5e94b24867db53980e8e0e111106fb950d7e75a28f2fe7b', 'cf471a189bd2bcb2d39348fb85d10954a39df16e78ac4c5c49ca9442f8e8f546', '04bea018bc1d7f0e4022cad13fe1f08a8351aa151718d6a78ed604c8c3a84c3b', 'ff0c948372be0698fc27a2994741e49551fa905a345f49a8f36f1d9a3f8771e9', '4ea517afc3d863ad9b0239d878521e66ee0014892c1a9c3dee54c4384c0f73a7', 'a189adca4eb984897c1473a27d5a3c4db2b3a6fc0e0da32b6ebaab923bdf3417', 'f6d63ede275981304ba39f58c290e2a42d6c361561b2d5613c37695445e0108c', 'e4cc26dc9b225ffec9c80a0cdbb452c6d2b73801b0e62c3f442a619464d8c7d1', 'd2a2ffa6701d3af2785e4803ec0ada63ae2b5edef74a06faa086d7b3cacf4f64', '4f5ef0f588b0bd694abeeb1d5e658e37a9de9fd732e1f214125470853fd5bada', '72fbabdc2dfa1056c9bf7350ea62b26034f02c2c416495fb2fc0cc3664f059ff', 'aee3fc19df4bfb90b68454cb1c5ca8cf8f993d016ca82cdf376bb7189632ffde', 'a272e807a8692c9972e6091418658cfdffef1d507e0807696d6d350739ce211b', 'ed91cd3801e3b9e0cb4039d59595823b70a151cf7b179ad9926522a40f1e2671', 'c6c518b8e6008a621fa4b462ea1981ddad653e87d3fc8bd238046d55124a529a', '3a73db7e4d1ee8c2d8607f0a4204fe7cc6a525a76a55b82cd66ad02af9d22a83', 'f60f115bfd12abb47c580183a5d93f44579508d7a33c08024eaa0e6ad97c723f', '1dd52f8cacb7e8d434136e08209d33936b50236807808c0aa9a870955935ce21', 'dc0585c0f8c66a1b906fa239a5cf9046c7a5e86eb4492657383f9720cdd08eb3', '6c83435387f807c99c7a42fe6158c8028252887d1d14969c380dae3bf929e321', '0abe5e32aab895fd116c946ce193c57634e60064b8cd237c7489cb067bde9b19', 'abcdb7e81d0318e3f6e1c5fd1a250e2259f7741b10a5b2033e6bb44408ea3ea5', '1ef98bb35365f334f985838036d1285e282f1aae9bba5b597a5537f574249ce3', '66466abc11607cdf9ee96a79a78d2edb38ba9eb2558fbd95cbbed656d67c1e1f', 'b2f8aa616dcac68de2a3db45ead2d1c21e1c44171ad0511029938c4ffb6144cc', 'f32eec42808d36660fb302b47d7421ac5ab1379f2d0060589e57944fbbbe1882', '34abfdc09b7863aa6027d25d66fa606df11db7e1471412eb991a8da6534c5266', '6747af9dc46c511f26996d911a7ac373beacb111dd56cc29af31f2557feca229', 'a21c3bde62fbf15eda411543149ab5d9a4555b8dcedbba8d70604060c7f8383d', '45931b27f0f88b0ece8099b45dfbe22302d24f1916f63649b5e052029afc6624', 'f7b208d27ceb37edbeead69edc514f969a2a6112f72a77fea681c0637b67e4a0', '7eba9b65fed023f02fe3c884537fe1ab3f778a971e7c48b30ab592c809e5c303', 'b80b515ae688676cab7c23e3c6596aee71aa93922db0bbd044e002844eb0058e', 'bcd681f02df6db9c4b0d6dd01eabb72efe308529e20f71d73a925fbb310e7a2b', '1487d156558944d5a5c4e9126f6b81a22349a9ef99c6036a28f58c0d9bb43e08', '31868fabd2524ff1081d601b1b497d1dc72a9e4d6f37c296f01eec6ac258ab6b', '8ea191358a3fb2728fc87f3ec9582b1e8a8d0ee3216e1a853499384a2a56c301', '2298d0af13f04b419976f1b831edd7bc5b756b948f8146cb68ea6259257f8509', '0f9b04a21a583a7154db9abc50479e1ba69efcdd3461000c82fe9e3e273e5544', 'adfabcdb92e26dce851e27573610f448e96e1aa6207435ee08d70934b83630e5', '2ee816619430e0e2543ea7ffb3ce8b01293bf67451204b9b5146d2b09a0f3a23', 'f2d408a0af5bdad08d3cd36e0f7bee5c74944642215ce6fa8983b4c79b507872', '9f474777550bba48dd959c792d8d815cd88099dbfb7e0ccde9941c4dee2c4a99', '42a6540d32fbee1f4b0979c916b84c224bc27836015b482449ce7494ad794537', '6e0fabb854eb24cb7204e618be8fc1939c3e2ba53bd83b2f966eec02858e72e0', '635994948ad540765eb2b6089fdeef659609fe8042fb25989d11514261dc426e', 'ec23acdd6097d65ecb7bdab90eaa1de96feae64de34d3dab1745a22855c0358c', 'ae4236aff3a59126a03ff3813f6769fb1713dfa745ef76ae857bc6939058d584', '10bd17ac02183d1f60cdb1c831d9121f70748e103d0cacec9bf508e30bd05d33', 'e5124910e3e0908ac97333c123879cc4d219e1c42206270c819806e4bed09c6c', '44174572366a408098e47e5df574d45fd87e4183a9a171e9c8b953d68403ac05', 'd6ad1c1c48233b95160581122113f99a43aaca3a9c379d5a558a07fe8f6f300a', 'f43a3e9901b2faea46854aa9b2278556229b43c4b5cb606c7e4c08222141ef57', '4270047ec7ca1fd3b920337a372ed36816ae7bfcc860d4d13e3f7fcfcdddf361', '85cc9af5dbe6a749ecfaa680e60f76d50dc33e1d55863d6de3e0704959b854ec', '9d290f36913dd7d4d79c88c45e4eb92b5eebf05d00d6f09093bd31e90d432452', '766d73aa3fdf7bc3270a2bbb7598750f4c42672b2feb423b3f07c244ff2151b5', '989a77b5db50965e8e3799378cb0c90d882c72d4f500d616418231dcb411acae', 'c5ae23a552b8e7d44a91157f217c0976b7e25ecc2b8d2da28fb0a35e12eca9f3', 'a11e0b5a408be6d1a61889ef6136369ce6de49ebe937ce17827c6c3a93d0a812', 'e62e98e4fc0a638f023db8f51373eb2aceafd78b2ff261a974df3d784ab7b489', '02e33bfd3b54cfb487420513292f5956175af8e63e5d459045adc64a2ac0ed8b', '1d4d9a87fb54cc247fc82488c4884939c1948c9628396178e7d220328c3c441d', 'd3ef44639b25b353656363093ca04940583455b2902922af565e95b33682ecca', 'd4f53746b72eeb74328d0c860bcfd9c6342228274d3f958dc5566535f170acee', '9b796a17fb4d751d68ed547975c94a46d9eb11cfc6517fd814dd56bb6bdd00bb', '4598387d501ab80043e0d1ed830d243a9f94f1d3b20e1184371d4b0630d66fd6', '68b6f8ac339d8c4702b7565993bb8c6ed53f37c88f541a0c2809b17768e947bb', 'e09f2f41833b8e7a860f1c26d199228b7f22f07b2539b5166a9d9e3cdd55a3df', '2115b0d7edbd92c6a567c7cf42e92209f40659d5e6fc055472e03f73e0623c22', '7368be3c09cbd640aee0c6ba198654e5eef1d8f6f52698e7e295a76f4e4b76cd', 'f066e22a1dfc067125c0aa2abd65ea8de90f9b16afe5fc385e3942de81b11a80', 'a878da3afbe86be71c1d350730c7c2196d7e662cef2037a1a2e0cda4e7102ac7', 'cadd1cd3a7a26bb6f396fcaf0b42db447903a5a81dc300ad79f8e2650100bef9', '90f85f2f3b1bdc57996dae84fb50f6a6b24b418bfcc0dbec459d591677ba73ce', '6c84f62f5e133e2133f1775bed8449b09da75b7e926e64cbbfc395b45278fcd6', '2361ee4e561edb8da89000ff52561d1c0095e6629e3ef01bf3701d9e11ba4efe', 'bc950ef6fe332a6e7887d433009cf31c1ab1f0ad7ede0e70b66c3c2cf21df9f1', 'e229f394d565fee6525a34c73f338d5f74a6bd3b5dc7422847c79fefbd7d2130', 'bc727ee3e7d2d660d6b624ac287fa96550b3c90ac4412a7c07442b0fae20f02d', 'a50fa7db8849f5e87353cb18aa7ec06577fb3551d0fcbd6d2fd3381a817fe4ad', '046baf221bae19494b74785ce8b339cf53040302feffab3a298bf9160cf348fe', '5396c26452eb009495dddd264af5cc503f463514e6f94304c6ebce5b92f5c479', '00354bb17ed9f6d99ecc8d014a0b4db69778fbc8ad8758dfcddcc1b175315454', '17f2eb05027fab5810655176869ae64d58a41e3931db31602b88049428be099a', '9799f727efb9a857c2220fb34fc1a0d918324e511a661ef8a6ebaa3c6529ab18', 'dbf54685d9e2ee16cdf1e34ecdac4fd557ce7cfb0445aa01c6533966f524367c', '049521245ed2c77986260dba1a02e18c88f46bc43a75354c824b4bd9dcf61c57', '155e8280de6bfa43bb25cb4ea80e39adf0f0efd8de3bb7d8d1804ec4dd7fd421', 'ce90af1a6a7735985d146101a82411c7d626de28221a3d222a7800f1ec249622', 'cec0ca9723313df3af65043e4e6dbdbeed4ce64a29a6b87deaee5551521a319c', '23b9ac7c870ec02d97b577eef09139856389840aa1cd548f40a71431a3108177', 'f9216723f273b3abce51d191eaa271b901693838b0cd317398cf329def0d3ba2', '07c80601d6852adaaeed584a0d86b8de35aaf96641faaa577f162acf23cbe5dd', '0c61679bb55eae6582c2fdd461645972d07bd74af5b900f86fb950087606d9d7', 'd4c2dd55952476b77dd758d8c9212cde423e267700e0144e4fd935e90b98ed20', '0e955d99640ed9765870e74bb121766cee7595cac80a0cdc8a17ba9bca0f0ae6', '9ba674356367f057cfa9dbc4eda5f45b63808203b9622414eea6fd2ff50c0247', 'deebed559ceef483b725ba20469ec575febe1e17f8e10a542ea2034171e677f7', '9fbdb4bd25a2cecbcebe71b3dc382a729b7e4050cb18ba55d1f5c93755b024a2', '0faf25439081ef61b55c4ce1d08fcb04e98329542ee9028ebb108d23c09eaa42', 'ae5c4d4159df4d405fd6e4ab56eb9f162dec8056c703c67f320cd15a171802e3', 'e0d03191c34fe613848bc34c6cd2459d0ae6a1e5668e4a908766f8fc47c268a8', '3933b14f0d6232c9778b0b6e207b8b6df4e3d1e2f82ff543f4163321c787c7bb', '85fa5af754e51c9da66d415ee575b83dd282e96ad66413611da2273725e26b4c', 'b6a490f85b9d9fb24f17f152ec9b477f34197d5931de9be9f089add96f8c9c93', '227859eb4cd76762dd24561de32fbe2f8150bbfb8167e344dbaf12d91a0e75e6', '3c913fe33b77872635559d28847a4e5d7fbbd527a330ff6bfee6ec6d8e919ef9', 'fc8e29078ef5c1c83dbc9f88e44fbb40d59f696521d897ccffdef0edaac77543', '983e1ca0040c3765028d4687c9cde03305d69aa8df62fb045910d015b9b95e26', 'd7afb7deaa3b15afb26c42d291ec88c38c620dfc2391dd4987e76a07fd16905d', '13b26dce0b8085b9264c11524182f9b4e3f044c4821497b6fdf1e7256f90120c', 'c7146f422c8b1efb0bc0554346f4d1c1fe4b9bb623a97eef79ca199aa3ed7ba5', '70d0ddc9b7f11bb36f2030a8f97d15b01c05393b0d70895da69ed401eed567a0', '73ba29a52faae0b0915a1a8e9ef9e8a6bab496e9c0a95a08598765b88c0aa6e1', '71121d7db34597fd0bf5e5744361626e2731d08d74391a1658568f3546f3df98', '9e0a09e07df5e856d2b33006edadcb28504d603f738c81ae8c1c85cf5fbf5c93', '788ed2779b49eb3f2171c7a58209d2c344f53b7da2c222e61baa069b080d3cd8', 'de36ae5d58ba4196226568271d232f40089a2bdad646dfbe6525eaafe17a5efa', '5f8ad34d848b4c1341e17fd1a37e110e3a39e996a1ce3ae7a4ed46b1c93d3326', 'a5b1384727f7dee7cbc08e4e5a819d58c7ad40862ae37fc13b54f339bcb1fd73', 'e633fac2572007de11bc1e647decd91eae6bc2974683953f28db21a4b55f4424', 'd2c5149c9f886cf0790e9a71223e9e8c6e3bcc6d2b88b046ad992f17b626edc9', 'f44c87c744197fd2658a920657bb41d9e7b43122024f51dac5212e9d574e5c07', '8c0a454168718f4f73f68a5079277c6dfd6e76d59f29673533c9823c638c927f', 'f6b7fa6d1dd75745fbdfbb0575855af58615c2d411c35156a546652b3ca3c6c7', 'bf112059a1bd66b10a35e09326bb449154bf3f713a5267dae8068970e9d5f674', '3bbecb1950ba522828a681278055d6cefec5084c7ea8f32175d57e56c10d3744', '81ef491972816504dc2ab1e3b980aafe641ea1203eeebd14eecbae850346fa68', '9628b6fb8e0850b8ebd3be6b3a24ae8acf7f05b04bc407545e7e09454e995c52', 'ed071ab11365c76b29e9366a2035d0c7b55e9405cc896b91ea94acd4e1a92cd2', '4df437d334ac241b9e9a8afe3e16264e7b465e76fe369c80cbeae0f307538444', '54857a3621ddc8230cf935ecfb8cba996c214dbde0906b2294a28bb627ee4a1a', '72426755b7fa762233eef53dbbdd9985bc73053afe1ab91cace1d2d6e961e5e9', '5e46527e6cef0a691ddfa80c05acd98641b2b37d62c4399146b62fb51ea630e5', '6bda6992ce404e61aa340e25bd4c88b4d986ad1758b51aa367f1019bcd989b8d', 'dfcf39b904bb6576c409da602fb6830f0294632ec26524a4354654a369db0640', 'a0ee8f5dfecfd110bdb17b8cf32f4f81bfae517fed8db36649cd03afc40accf2', '0916d01515430c5fde2478e0c0cf5f97c0284da5666c3511f1bba788486bb93d', '5417d9644844f4b375004b1dfafbb789970ffdb96f85785f15a07990a70ccdfe', 'b803751a9f8758cb36f7e6b29f9cf75898f0a41dd6fe8a2010df92b2a35cd147', '690b2ae33887a131b6ddbf1c4caba2102e3ec937ca7afbb14aa4d9e44824b401', 'f8fe44908831f75ff7c2f2a8b6a0b06eaa63380a71cd364c21f6e790b5ab9617', 'a119361a1cf6c3d08f3d0526d6b8e5332de93682e5aca9f415c9f06bca5d5955', 'a22bd55e7405bdc90098dddcc467fe42dc519ea4ab1b7079325efeeda15a8e64', '126a6ccef12f016d9c9abeddb2c3de13b417202c0228c37f340d63f248b2dc23', '617b04ab2290614fe501fc28e8bdd5d712d50d06a4a791e13db5d6555dc9b637', 'edd03e48b5ead4af683d11197db3eea811aefbaecfcfa2050a034e33efee9b6e', 'ed2868f74be70ad3916f672391b7bab0e0de6385db0e538347e5c3d39d38e5ad', 'a9f64077d2e3e2c7b7f21f4fc5faba3e5438bf6311385ceaac00789f77f8bf0c', 'fb89ebf276ec3f3cc2ce62296582afc5a409e7761be48b739a3dd4cc3d2b3436', '05add0ce95e5a43f13576ffbf86cc8b660b1ba8fedc5becda1074c48a6192b93', 'facf533d869f3d27222db73b739863805f063ac84c6148dd2a6a912163ddea00', 'e93165af46d9f41427143d8b503877191be749e500db7e94c6357e6a914bf18c', '6f490e6164a2a331eddde55e5b329713b12795292ba2a384eefe70943dc404d3', 'c0e8b53ba6f1e5140932ed8cec1906e91faa584da7cd6a2713d6068acae8c1d7', 'bf82df97568ff186425fc778f65ae3f0c18584dd897a4bc7f82fea921954838e', '550f66bb49d955bdb7ed7ed9165991b507ec86f611eeac02331c178fbbd80bcf', 'afa45213fad56f7467a4041a4b434ea364653fdf83d7f7b25d16b18a9a10b8c5', '3302df06194c8cdcc12a273e39f47a92b2e659f47f68623f325185d645246e1b', '7fe265b19d4a3319d78962275f6d1a27758855590a069e49928f161c270c0d34', 'a6548b3fd34a68c983ad67615c3a51b68c8a01a0cf8d8723d487a177c8be37eb', 'ef954d6917565a5f2c1f6cedf77e9dcbbd5936e194f4c68fe2e5b38b60610aa8', '301de203628db890912282d84e609e004743512fe05aa440faecb1223affd565', '9920d78838dfc458b505ea0882d6fc1381fc47ec16e16a455a66702f6d0b75ad', 'cb1a7705e7cfeef5626c0c40fc9c92aaa569b10b0d96a8483796f346cc879da4', '6cdded60808561633bc55c496c57a0665d15cc1dce97108f019e76a484912ff0', '6efc4c6e253b0ba064295addf35c52e2bb0a8a00f6c9ef64c2ef855fd99dbf17', '064398fddd5f6ca34101eb502e891526e687aec68c44b5a26860f9869a42be79', '4d210bc1d23f7db3d96204acaaebb571a7d91609659e5c103fcef99f07c9e77d', '5882e0c61c7b1af486ebbf20d6e190f18b0c84f6fb71417447e415d6e9cb9297', '2ea6b1737291e19566e7b59b07a685ceb1d72a3a8429db0d464a4ab6e3d10304', '4efac3f6140b94dde98897dbdacd43619df65e0a6af129a0196e9de5789fd1ca', '533d93df83d44280580fd451d6d923764e6e4dee37f36c397208e81f51429395', 'a38d4ff8a91bacd86c0c897508fc5a2ed0368c37be759956b46e6ed7e55e5bab', '14325185889ba6c1d3a78c759e279ee08e4469d7ccb55bdc8aabe2f2272666f6', '133fcfe8a509e8e46725adddc70e73b2ad4a2954861338006477c3fc2dfc9b0f', 'f160c5f4117b69af9cb5e59770aa619004c6ee6c7005a7009369843f822dba25', '0f1bcf7a1bb76c0d9f17605ea166feb7f580167d5b29ee5578d8918edb547982', 'd11e4f5eedd0e01c93cf13e8782a6ec2952a51852f1cb0c0cefb8c93a249afd4', 'a7076e6a946512ce7e446349c2adb7ece15f004c79fb27489a43db75f180b539', '84bddde30450876e615550c1532359ad30636cf7ab340fc7336ae6c61704f191', '78b4ec5e4db38dee49cbb4dabade14385bfee6d07d40a7055fadc799de729b81', 'cd154dac6e76cd046b0570d2c8fd738ee8c958e71bf42983332f6116a5350a6a', 'dd4760499e5d401c018b040e8a1a80e5472dfec84a8cdcbc13302a502dde3c18', '35f8cabd33d49917f8a09d40497793e074b0a171105dc6e2f6190dfe796a1d37', '339af8a5dedcae4850204c02217a41c541e96900b33c7b75135e7be47ee66de2', 'fc8198738224a011d8e7355b2675ad8e9a0cb0b940ba490fd5542a64beafd58d', 'b8ef244b944ebcbfebd3a60720173d671179f27626a3357fdf21a2a2c46a5098', '79ff6c24d5588e22018b7c0b22f8bce1f0df65f1e844efac4fba00c41c2b88a3', '9c450d32a786160d95de21c41320822bfbb3ea7ed3db77912fdd299d03bbb04e', '117afe7789c8cc05ee3840a2f21e2fdf5655982a1197104982f0bbb99930abef', '485b0683abff2a39d5d0f729e44dd422b15f1acfe0f5dc67721d4b5166a0acce', 'b1c550f2decd15b42744bf93e2f2cb34ad7fe197ab1eb7a34780dddca37ded4e', '96cb7cb30a2cc40bb11230b4a6f206f30ff2d9eceb3de8214404971498181b0c', 'c3a9dc3e7a7e64989debdbc054ba82e4ed0ed3f438a167c9f469b297badf4e25', '8ef49198d095a9395aefd49c0109ad29d7fb257dcd4015620b31d4e198163537', 'edb82342e6def9e4687f9eb43880552000699b233e0de0d888fcd3eb46384b3e', 'd8a0a71fa228a67dd6922c932624b2d5d9453df7d2cca4f6a10c97e83de22d20', '286d3851641c3de08edbea3a693acdf245503e76ef71f9d8286c428e700cb366', '89b4da8c09bff64c278f4ffeaab7591b1edc58544c0625f3f5594b8c989507d8', '1568ea91c7e43a93a02aa31a010a7822ddc463da46950b71dd3d49af593c0b59', 'd49dec12e1373c0c68cb4819b6c792fef737d0220a8e350f6d8ec2598e86cd68', 'b8d456755a41d25c274f2e8200e918d1d7963d8d242eb1c7dd54af029d7fb391', 'a0e0751e71d97e51c16d5f7848b7ef43e9220a0800a24cb3de33d048826a2472', '352946a80a601abe7740a74bfac2da91002c8ac67217febff10882ba0466170d'},
  ),
  BundledPluginEntry(
    manifest: PluginManifestCodec.decode(utf8.encode(
r'''{
  "schemaVersion": 1,
  "abiVersion": 2,
  "id": "nyx-tavern-mvu",
  "name": "MVU 变量更新",
  "version": "1.0.0",
  "minAppVersion": "1.0.0",
  "entry": "index.js",
  "capabilities": [],
  "contributions": {
    "sessionAutoStart": true
  }
}''',
    )),
    digest: '82614ed326477aac68704d6b6735e84444fd839cfd72c900aa3f1eab720acd88',
    assetPath: 'assets/plugins/bundled/nyx-tavern-mvu.tpg',
    summary: r'''回复变量指令、规则导入与状态栏配置。''',
    previousDigests: {'a448a1ad6679e575a0d22e8585c2317de2828d043617fc6d29b21581ff88a833', 'ed6644594a509c7ed5e914df32c97a064e273ff516351921a24a718cbdb313b0', 'b966689fca88b396a4952ed67c7e6715af5a40d03596d23240ce630e9db27127', '41010e4e3c444454e44b3f630033a2e6c5b98e932dd4f62065779ccf8d391351', 'e8caa2c049ed08954346f08a3d63725d614f3bd6df124d6a9b3cd4fa6923cf1a'},
  ),
  BundledPluginEntry(
    manifest: PluginManifestCodec.decode(utf8.encode(
r'''{
  "schemaVersion": 1,
  "abiVersion": 2,
  "id": "nyx_opening_selector",
  "name": "开场选择",
  "version": "1.0.0",
  "minAppVersion": "1.0.0",
  "entry": "index.js",
  "css": [],
  "assets": [],
  "capabilities": [
    "ui.render",
    "chat.read",
    "variables.read",
    "variables.write",
    "prompt.write",
    "storage.local",
    "events.subscribe"
  ],
  "contributions": {
    "sessionAutoStart": true,
    "slots": [
      "chatStatusHud",
      "pluginSettings"
    ],
    "settingsSchema": [
      {
        "key": "injectPrompt",
        "label": "注入开局设定",
        "type": "toggle",
        "defaultValue": true
      }
    ],
    "permissions": [
      "ui.render",
      "chat.read",
      "variables.read",
      "variables.write",
      "prompt.write",
      "storage.local",
      "events.subscribe"
    ],
    "dependencies": {}
  }
}''',
    )),
    digest: '9f07e826a1a5e61118c52b343d3ef252c7cb5b3bf57de06f0591e60280a49dc3',
    assetPath: 'assets/plugins/bundled/nyx_opening_selector.tpg',
    summary: r'''按卡片配置选择开局，保存选择并注入开局设定。''',
    defaultEnabled: false,
    previousDigests: {'5687a899100f5d3dc779d7384d00afaa4dc2153c3b6d260012b7a6ff511eeeb1', '61c0357b3d11078f4c77fbae2bd8f946b925567e2eab4262b72d6c39a57cd9b7'},
    legacyStateDigests: {'e736006c1ec00220d14c6011feb093cd2c9ea287381d581da1454091e05d7b60'},
  ),
  BundledPluginEntry(
    manifest: PluginManifestCodec.decode(utf8.encode(
r'''{
  "schemaVersion": 1,
  "abiVersion": 2,
  "id": "nyx_roster_selector",
  "name": "角色编队",
  "version": "1.0.0",
  "minAppVersion": "1.0.0",
  "entry": "index.js",
  "css": [],
  "assets": [],
  "capabilities": [
    "ui.render",
    "variables.read",
    "variables.write",
    "prompt.write",
    "events.subscribe"
  ],
  "contributions": {
    "sessionAutoStart": true,
    "slots": [
      "chatStatusHud",
      "chatOverlay",
      "pluginSettings"
    ],
    "settingsSchema": [
      {
        "key": "injectPrompt",
        "label": "注入在场角色摘要",
        "type": "toggle",
        "defaultValue": true
      }
    ],
    "permissions": [
      "ui.render",
      "variables.read",
      "variables.write",
      "prompt.write",
      "events.subscribe"
    ],
    "dependencies": {}
  }
}''',
    )),
    digest: 'c11bf76a39f9efaa9dbd7f30992904116f4f627c1cc6b5fd48887fde816c8cf8',
    assetPath: 'assets/plugins/bundled/nyx_roster_selector.tpg',
    summary: r'''从卡片角色池筛选编队，保存队伍并注入在场角色。''',
    defaultEnabled: false,
    previousDigests: {'aee356440cf7d7e7656cbb099f991f4610506a5fbde223d0b38d4ac513b229e9', '7c99cd2f5c0b1fee5843f8be0a632b637242156fd2f3c7571b8cfa6f642f170f'},
    legacyStateDigests: {'627282c2581567626d9928cf5ba3bfbf19ca2cac1424ef3a09769fe8485f27a3'},
  ),
  BundledPluginEntry(
    manifest: PluginManifestCodec.decode(utf8.encode(
r'''{
  "schemaVersion": 1,
  "abiVersion": 2,
  "id": "nyx_status_hud",
  "name": "增强状态栏",
  "version": "1.0.0",
  "minAppVersion": "1.0.0",
  "entry": "index.js",
  "css": [],
  "assets": [],
  "capabilities": [
    "ui.render",
    "variables.read",
    "variables.write",
    "events.subscribe",
    "events.publish"
  ],
  "contributions": {
    "sessionAutoStart": true,
    "slots": [
      "chatStatusHud",
      "pluginSettings"
    ],
    "settingsSchema": [
      {
        "key": "showCompact",
        "label": "顶栏显示状态条",
        "type": "toggle",
        "defaultValue": true
      }
    ],
    "permissions": [
      "ui.render",
      "variables.read",
      "variables.write",
      "events.subscribe",
      "events.publish"
    ],
    "dependencies": {}
  }
}''',
    )),
    digest: '97d4a13674e0744dfdbde63b81e0c0cb161cd67f88193386c7d52bf8fbd55574',
    assetPath: 'assets/plugins/bundled/nyx_status_hud.tpg',
    summary: r'''声明式状态栏与交互面板，绑定当前会话变量。''',
    defaultEnabled: false,
    previousDigests: {'de5c1078cfbba4e79489d8eb25ab5f28067226a274a706ef8bb716334b9bc165', '24ec4a01c5e7260c29e327c043807fbcd767d048b602c881ea9458f18fc3420c', '38f8ba103f17c934343f8a25bc11a5f26b36a9cf6db2ded35b0dabaa603ae65a'},
    legacyStateDigests: {'f9d72d8924087e3dd79767969baa3b2f44084b2f61f3789fda9735cf0a3fa9b6'},
  ),
  BundledPluginEntry(
    manifest: PluginManifestCodec.decode(utf8.encode(
r'''{
  "schemaVersion": 1,
  "abiVersion": 2,
  "id": "nyx-phone",
  "name": "小手机",
  "version": "1.0.0",
  "minAppVersion": "1.0.0",
  "entry": "index.js",
  "css": [],
  "assets": [],
  "capabilities": [
    "chat.read",
    "variables.read",
    "storage.local",
    "events.subscribe",
    "ui.render",
    "prompt.write"
  ],
  "contributions": {
    "sessionAutoStart": true,
    "slots": [
      "pluginSettings"
    ],
    "settingsSchema": [
      {
        "key": "autoInject",
        "label": "手机内容注入提示词",
        "type": "toggle",
        "defaultValue": true
      },
      {
        "key": "contextMessages",
        "label": "注入的手机消息条数",
        "type": "number",
        "defaultValue": 6,
        "min": 0,
        "max": 20
      }
    ],
    "permissions": [
      "chat.read",
      "variables.read",
      "storage.local",
      "events.subscribe",
      "ui.render",
      "prompt.write"
    ],
    "dependencies": {}
  }
}''',
    )),
    digest: '059d447c542716cd39fa3f333beefc23be6c7d5df955113e7c216545be058d79',
    assetPath: 'assets/plugins/bundled/nyx-phone.tpg',
    summary: r'''会话内的手机消息、联系人、动态和备忘。''',
    defaultEnabled: false,
    previousDigests: {'197adbb63d4267d4b36081e6e370ae7635c053de4598099528ca6d70f678038d', '7e237702ceeb444b45f7c7357b0e348fd3d0a2dd9c5f397ff368aecf82195e5e'},
    legacyStateDigests: {'282bcfba7ea85e0c465a8c05daaf9746966c62a678b2912d8266b9bdd7271ae7'},
  ),
  BundledPluginEntry(
    manifest: PluginManifestCodec.decode(utf8.encode(
r'''{
  "schemaVersion": 1,
  "abiVersion": 2,
  "id": "dynamic-story-events-native",
  "name": "动态剧情事件",
  "version": "1.0.0",
  "minAppVersion": "1.0.0",
  "entry": "index.js",
  "css": [],
  "assets": [],
  "capabilities": [
    "chat.read",
    "chat.generate",
    "variables.read",
    "variables.write",
    "prompt.write",
    "events.subscribe",
    "commands.register",
    "ui.render",
    "storage.local",
    "resources.write"
  ],
  "contributions": {
    "sessionAutoStart": true,
    "applicationImportEntry": "application_import.js",
    "slots": [
      "pluginSettings",
      "composerSuggestions",
      "chatAppBarActions"
    ],
    "settingsSchema": [
      {
        "key": "enabled",
        "label": "自动推演事件",
        "type": "toggle",
        "defaultValue": true
      },
      {
        "key": "interval",
        "label": "触发间隔（回合）",
        "type": "number",
        "defaultValue": 3,
        "min": 1,
        "max": 50
      },
      {
        "key": "intensity",
        "label": "事件强度",
        "type": "slider",
        "defaultValue": 2,
        "min": 1,
        "max": 5
      },
      {
        "key": "style",
        "label": "剧情风格",
        "type": "select",
        "defaultValue": "温柔发糖",
        "options": [
          "温柔发糖",
          "奇遇冒险",
          "悬疑伏笔"
        ]
      },
      {
        "key": "promptDepth",
        "label": "事件提示深度",
        "type": "number",
        "defaultValue": 0,
        "min": 0,
        "max": 32
      }
    ],
    "permissions": [
      "chat.read",
      "chat.generate",
      "variables.read",
      "variables.write",
      "prompt.write",
      "events.subscribe",
      "commands.register",
      "ui.render",
      "storage.local",
      "resources.write"
    ],
    "dependencies": {}
  }
}''',
    )),
    digest: 'd346b3ef7e2e9c4e481ede10d437c4e9b52ebc4e8bd14e23be73b43e6658bf0e',
    assetPath: 'assets/plugins/bundled/dynamic-story-events-native.tpg',
    summary: r'''按回合冷却推演剧情事件，支持取消和单轮提示注入。''',
    defaultEnabled: false,
    previousDigests: {'4db805f93ab7aae4192396c6b019fd6453eca99941138d27e0cabec1d1391406', 'dabb55e1a3bc69d7e3bcf24e21473f9a288dfdba466af52809cf2d3c2d1bb978'},
    legacyStateDigests: {'1b58b463faa62a5130eecf8f44b02ddf25559db9c842d4ade2812344c280a0cf'},
  ),
]);
