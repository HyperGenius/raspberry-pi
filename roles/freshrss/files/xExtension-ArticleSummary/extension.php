<?php
declare(strict_types=1);

/**
 * roles/article_summary が書き出した要約（<記事の ID>.json）を、記事の先頭に表示する。
 * 要約は外部の記事から LLM が作った文なので、必ずエスケープする。
 */
final class ArticleSummaryExtension extends Minz_Extension {
	private const DIRECTORY = '/srv/article-summaries';
	private const LINES = ['topic' => '内容', 'points' => '要点', 'audience' => '読者'];

	#[\Override]
	public function init(): void {
		$this->registerHook(Minz_HookType::EntryBeforeDisplay, [$this, 'addSummary']);
	}

	public function addSummary(FreshRSS_Entry $entry): FreshRSS_Entry {
		// このフックは API（greader.php）・RSS の配信・エクスポートでも呼ばれる。そこで足すと、rss-embedding が取り込む本文に
		// 要約が混ざるので、画面に表示するときだけにする
		if (Minz_Request::controllerName() !== 'index' || !in_array(Minz_Request::actionName(), ['normal', 'reader'], true)) {
			return $entry;
		}
		$id = $entry->id();
		if (!ctype_digit($id)) {
			return $entry;
		}
		$json = @file_get_contents(self::DIRECTORY . '/' . $id . '.json');
		$summary = is_string($json) ? json_decode($json, true) : null;
		if (is_array($summary)) {
			$entry->_content(self::render($summary) . $entry->content(false));
		}
		return $entry;
	}

	/** @param array<mixed> $summary */
	private static function render(array $summary): string {
		if (($summary['status'] ?? '') !== 'ok') {
			return '<blockquote><p><strong>要約なし</strong>: ' . self::text($summary['reason'] ?? '') . "</p></blockquote><hr />\n";
		}
		$html = '';
		foreach (self::LINES as $key => $label) {
			$html .= '<strong>' . $label . '</strong>: ' . self::text($summary[$key] ?? '') . "<br />\n";
		}
		$source = ($summary['source'] ?? '') === 'feed' ? 'フィードの本文' : '記事の全文';
		if (!empty($summary['truncated'])) {
			$source .= '（長いので途中まで）';
		}
		return '<blockquote><p>' . $html . '<small>' . $source . "から LLM が要約</small></p></blockquote><hr />\n";
	}

	private static function text(mixed $value): string {
		return is_string($value) ? htmlspecialchars($value, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8') : '';
	}
}
