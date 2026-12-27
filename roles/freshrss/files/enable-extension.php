<?php
// 引数: ユーザー、拡張の名前（metadata.json の name）。有効でなければ有効にして changed を出力する
declare(strict_types=1);
require '/var/www/FreshRSS/cli/_cli.php';

cliInitUser($argv[1]);
if (Minz_ExtensionManager::findExtension($argv[2]) === null) {
	fail('拡張が見つからない: ' . $argv[2]);
}
$conf = FreshRSS_Context::userConf();
$enabled = $conf->extensions_enabled;
if (empty($enabled[$argv[2]])) {
	$enabled[$argv[2]] = true;
	$conf->extensions_enabled = $enabled;
	if (!$conf->save()) {
		fail('設定を保存できない');
	}
	echo "changed\n";
}
