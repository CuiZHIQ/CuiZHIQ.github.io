param(
    [ValidateSet("Content", "Styles", "Behavior", "All")]
    [string]$Check = "All"
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$aboutPath = Join-Path $repoRoot "_pages/about.md"
$scssPath = Join-Path $repoRoot "assets/css/main.scss"
$scriptsIncludePath = Join-Path $repoRoot "_includes/scripts.html"
$newsScriptPath = Join-Path $repoRoot "assets/js/news-scroll.js"
$visitorMapPath = Join-Path $repoRoot "_includes/visitor-map.html"
$about = Get-Content -Raw -LiteralPath $aboutPath
$scss = Get-Content -Raw -LiteralPath $scssPath
$scriptsInclude = Get-Content -Raw -LiteralPath $scriptsIncludePath
$newsScript = if (Test-Path -LiteralPath $newsScriptPath) {
    Get-Content -Raw -LiteralPath $newsScriptPath
} else {
    ""
}
$visitorMap = Get-Content -Raw -LiteralPath $visitorMapPath
$failures = [System.Collections.Generic.List[string]]::new()

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { $script:failures.Add($Message) }
}

function Assert-BalancedTag([string]$Markup, [string]$TagName) {
    $tokens = [regex]::Matches($Markup, "(?i)</?$TagName\b[^>]*>")
    $depth = 0
    $openingCount = 0
    $closingCount = 0
    $underflow = $false

    foreach ($token in $tokens) {
        if ($token.Value -like '</*') {
            $closingCount++
            if ($depth -eq 0) {
                $underflow = $true
            } else {
                $depth--
            }
        } elseif ($token.Value -notmatch '/\s*>$') {
            $openingCount++
            $depth++
        }
    }

    Assert-True (-not $underflow) "Found a closing <$TagName> tag before its opening tag."
    Assert-True ($openingCount -eq $closingCount -and $depth -eq 0) "Unbalanced <$TagName> tags: $openingCount opening, $closingCount closing."
}

function Assert-BalancedContainerNesting([string]$Markup) {
    $tokens = [regex]::Matches($Markup, '(?i)</?(details|div)\b[^>]*>')
    $stack = [System.Collections.Generic.List[string]]::new()

    foreach ($token in $tokens) {
        $name = ([regex]::Match($token.Value, '(?i)(details|div)')).Value.ToLowerInvariant()
        if ($token.Value -like '</*') {
            if ($stack.Count -eq 0) {
                Assert-True $false "Found a closing <$name> tag without an open container."
            } elseif ($stack[$stack.Count - 1] -ne $name) {
                Assert-True $false "Container nesting mismatch: expected </$($stack[$stack.Count - 1])> before </$name>."
                $stack.RemoveAt($stack.Count - 1)
            } else {
                $stack.RemoveAt($stack.Count - 1)
            }
        } elseif ($token.Value -notmatch '/\s*>$') {
            $stack.Add($name)
        }
    }

    Assert-True ($stack.Count -eq 0) "Unclosed container tags remain: $($stack -join ', ')."
}

function Assert-LocalImageReferences([string]$Markup, [string]$Root) {
    $imagePattern = '<img\b[^>]*\bsrc\s*=\s*(?:"(?<doubleSrc>[^"]+)"|''(?<singleSrc>[^'']+)'')'
    $imageMatches = [regex]::Matches($Markup, $imagePattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    $srcAttributeMatches = [regex]::Matches($Markup, '(?i)<img\b[^>]*\bsrc\s*=')
    Assert-True ($imageMatches.Count -eq $srcAttributeMatches.Count) "Could not parse every local image src attribute."

    $imageFiles = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
    if (Test-Path -LiteralPath $Root -PathType Container) {
        foreach ($file in Get-ChildItem -LiteralPath $Root -File -Recurse) {
            $relativePath = [System.IO.Path]::GetRelativePath($Root, $file.FullName).Replace('\', '/')
            if (-not $imageFiles.ContainsKey($relativePath)) {
                $imageFiles.Add($relativePath, $file.FullName)
            }
        }
    } else {
        Assert-True $false "Missing repository root."
    }

    $localReferenceCount = 0
    foreach ($match in $imageMatches) {
        $source = if ($match.Groups['doubleSrc'].Success) {
            $match.Groups['doubleSrc'].Value
        } else {
            $match.Groups['singleSrc'].Value
        }

        # Protocol and protocol-relative URLs are not repository-local assets.
        if ($source -match '^(?:[A-Za-z][A-Za-z0-9+.-]*:|//)') { continue }

        $localReferenceCount++
        $normalizedSource = ($source -split '[?#]', 2)[0].Replace('\', '/')
        while ($normalizedSource.StartsWith('./', [System.StringComparison]::Ordinal)) {
            $normalizedSource = $normalizedSource.Substring(2)
        }
        $normalizedSource = $normalizedSource.TrimStart('/')
        try {
            $normalizedSource = [System.Uri]::UnescapeDataString($normalizedSource)
        } catch {
            Assert-True $false "Invalid URL encoding in local image: $source"
            continue
        }

        # Ordinal dictionary lookup preserves case sensitivity even on Windows.
        Assert-True ($imageFiles.ContainsKey($normalizedSource)) "Missing or case-mismatched local image: $source"
    }

    Assert-True ($localReferenceCount -gt 0) "Expected at least one local image reference."
}

if ($Check -in @("Content", "All")) {
    Assert-True ($about.Contains('I have published over ten papers in leading journals and conferences.')) "About Me must mention the publication record."
    Assert-BalancedTag $about "details"
    Assert-BalancedTag $about "div"
    Assert-BalancedContainerNesting $about

    $detailMatches = [regex]::Matches($about, '(?s)<details\b(?<attrs>[^>]*)>(?<body>.*?)</details\s*>')
    Assert-True ($detailMatches.Count -eq 4) "Expected four details elements."

    $publicationSections = [System.Collections.Generic.List[object]]::new()
    foreach ($detailMatch in $detailMatches) {
        $attrs = $detailMatch.Groups['attrs'].Value
        if ($attrs -notmatch '(?:^|\s)class="publication-section"(?:\s|$)') { continue }

        $body = $detailMatch.Groups['body'].Value
        $summaryMatches = [regex]::Matches($body, '(?s)<summary\b[^>]*class="publication-summary"[^>]*>(?<summaryBody>.*?)</summary\s*>')
        Assert-True ($summaryMatches.Count -eq 1) "Each publication section must contain exactly one publication summary."

        $title = ""
        $displayCount = -1
        if ($summaryMatches.Count -eq 1) {
            $summaryBody = $summaryMatches[0].Groups['summaryBody'].Value
            $titleMatches = [regex]::Matches($summaryBody, '<span\b[^>]*class="publication-summary-title"[^>]*>(?<title>[^<]*)</span\s*>')
            $countMatches = [regex]::Matches($summaryBody, '<span\b[^>]*class="publication-count"[^>]*>(?<count>\d+) papers?</span\s*>')
            Assert-True ($titleMatches.Count -eq 1) "Each publication summary must contain exactly one title."
            Assert-True ($countMatches.Count -eq 1) "Each publication summary must contain exactly one paper count."
            if ($titleMatches.Count -eq 1) { $title = $titleMatches[0].Groups['title'].Value.Trim() }
            if ($countMatches.Count -eq 1) { $displayCount = [int]$countMatches[0].Groups['count'].Value }
        }

        $acceptedCount = ([regex]::Matches($body, 'class="badge badge--accepted"')).Count
        $preprintCount = ([regex]::Matches($body, 'class="badge badge--preprint"')).Count
        $paperCount = ([regex]::Matches($body, 'class=[''"]paper-box[''"]')).Count
        Assert-True (($acceptedCount + $preprintCount) -eq $paperCount) "Every paper card in '$title' must have exactly one classified badge."

        $publicationSections.Add([pscustomobject]@{
            Title = $title
            DisplayCount = $displayCount
            PaperCount = $paperCount
            AcceptedCount = $acceptedCount
            PreprintCount = $preprintCount
            IsOpen = ($attrs -match '(^|\s)open(?:\s|$)')
        })
    }

    Assert-True ($publicationSections.Count -eq 4) "Expected four publication-section disclosures."
    Assert-True (([regex]::Matches($about, 'class="publication-summary"')).Count -eq 4) "Expected four publication summaries."
    Assert-True (([regex]::Matches($about, 'class=[''"]paper-box[''"]')).Count -eq 23) "Expected 23 paper cards."

    $expectedSections = @(
        @{ Title = 'First-Author Accepted Papers'; Papers = 7; Accepted = 7; Preprint = 0; Open = $true },
        @{ Title = 'First-Author Preprints'; Papers = 2; Accepted = 0; Preprint = 2; Open = $false },
        @{ Title = 'Co-Authored Papers'; Papers = 8; Accepted = 8; Preprint = 0; Open = $false },
        @{ Title = 'preprint Papers'; Papers = 6; Accepted = 0; Preprint = 6; Open = $false }
    )

    foreach ($expected in $expectedSections) {
        $matches = @($publicationSections | Where-Object { $_.Title -eq $expected.Title })
        Assert-True ($matches.Count -eq 1) "Expected exactly one publication section named '$($expected.Title)'."
        if ($matches.Count -eq 1) {
            $section = $matches[0]
            Assert-True ($section.DisplayCount -eq $expected.Papers) "Section '$($expected.Title)' has the wrong displayed paper count."
            Assert-True ($section.PaperCount -eq $expected.Papers) "Section '$($expected.Title)' has the wrong number of paper cards."
            Assert-True ($section.AcceptedCount -eq $expected.Accepted) "Section '$($expected.Title)' has the wrong accepted-badge distribution."
            Assert-True ($section.PreprintCount -eq $expected.Preprint) "Section '$($expected.Title)' has the wrong preprint-badge distribution."
            Assert-True ($section.IsOpen -eq $expected.Open) "Section '$($expected.Title)' has the wrong open state."
        }
    }

    $expectedTitles = @($expectedSections | ForEach-Object { $_.Title })
    foreach ($section in $publicationSections) {
        Assert-True ($expectedTitles -contains $section.Title) "Unexpected publication section: '$($section.Title)'."
    }
    $openSections = @($publicationSections | Where-Object { $_.IsOpen })
    Assert-True ($openSections.Count -eq 1 -and $openSections[0].Title -eq 'First-Author Accepted Papers') "Only First-Author Accepted Papers may be open by default."

    Assert-True (([regex]::Matches($about, 'class="badge badge--accepted"')).Count -eq 15) "Expected 15 accepted badges."
    Assert-True (([regex]::Matches($about, 'class="badge badge--preprint"')).Count -eq 8) "Expected eight preprint badges."
    Assert-True ($about.Contains('<div class="badge badge--accepted">ICLR 2027</div><img src=''images/scope-router.png''')) "SCOPE-Router must have an ICLR 2027 accepted badge."
    Assert-True (([regex]::Matches($about, 'class="badge"')).Count -eq 0) "Found an unclassified publication badge."
    Assert-True (-not $about.Contains('Assistant Professor [Wentao Zhang](https://github.com) (PKU) to develop automated research agents')) "Research Topics still contains the removed Wentao Zhang clause."
    Assert-True ($about.Contains('I have also collaborated with [Jiahao Yuan](https://jhcircle.github.io/) (ECNU).')) "Jiahao Yuan collaboration sentence is missing."
    Assert-True ($about.Contains('<em>2024.06 - 2024.08</em>, Yangtze River Delta Information Intelligence Innovation Research Institute, China.')) "Yangtze institute internship is missing."
    Assert-True ($about.Contains('<em>2026.07 - 2026.11</em>, Evolvent AI.')) "Evolvent AI internship is missing."
    Assert-True ($about.Contains('[LLMSR@XLLM25: Less is More: Enhancing Structured Multi-Agent Reasoning via Quality-Guided Distillation](https://aclanthology.org/2025.xllm-1.23/)')) "Less is More title or official link is missing."
    Assert-True ($about.Contains('[Grounding 3D Affordance from Human-Object-Interaction Videos via Multimodal Large Language Model](https://openreview.net/forum?id=lSZXrNId2d)')) "VideoAfford must use its NeurIPS OpenReview title and link."
    Assert-True ($about.Contains('<div class="badge badge--accepted">NeurIPS 2026</div><img src=''images/videoafford.png''')) "VideoAfford must have a NeurIPS 2026 accepted badge."
    Assert-True ($about.Contains('**NeurIPS 2026**')) "VideoAfford NeurIPS 2026 venue text is missing."
    Assert-True (-not $about.Contains('[VideoAfford: Grounding 3D Affordance from Human-Object-Interaction Videos via Multimodal Large Language Model](https://arxiv.org/abs/2602.09638)')) "The outdated VideoAfford arXiv entry is still present."
    Assert-True ($about.Contains('Jiahao Yuan, Xingzhe Sun, Xing Yu, Jingwen Wang, Dehui Du, **Zhiqing Cui**, Zixiang Di')) "Less is More author order is incorrect."
    Assert-True ($about.Contains('**XLLM@ACL 2025 (Shared Task, 3rd Place)**')) "Less is More venue is incorrect."
    $lessIsMoreHeader = '<div class=''paper-box''><div class=''paper-box-image paper-box-image--landscape''><div><div class="badge badge--accepted">ACL 2025</div><img src=''images/less-is-more-poster.png'' alt="Less is More poster" width="100%"></div></div>'
    Assert-True ($about.Contains($lessIsMoreHeader)) "Less is More ACL 2025 accepted badge or poster header is missing."
    Assert-True ($about.Contains('class=''paper-box-image paper-box-image--landscape''')) "Less is More landscape image container is missing."
    Assert-True ($about.Contains('src=''images/less-is-more-poster.png'' alt="Less is More poster"')) "Less is More official landscape poster is missing."
    Assert-True (([regex]::Matches($about, 'class="internship-item"')).Count -eq 2) "Expected two branded Internship rows."
    Assert-True ($about.Contains('src=''images/yangtze-info-institute.svg'' alt="Yangtze River Delta Information Intelligence Innovation Research Institute logo"')) "Yangtze institute logo is missing."
    Assert-True ($about.Contains('src=''images/evolvent-ai.png'' alt="Evolvent AI logo"')) "Evolvent AI logo is missing."
    Assert-True ($about.Contains('href="https://www.ustciscr.cn/"')) "Yangtze institute official link is missing."
    Assert-True ($about.Contains('href="https://evolvent.co/"')) "Evolvent AI official link is missing."
    Assert-True (-not $about.Contains('class="internship-text" markdown="1"')) "Internship text must use balanced plain HTML instead of inline Kramdown containers."
    Assert-True (([regex]::Matches($about, 'class="internship-logo internship-logo--')).Count -eq 2) "Expected a logo-specific modifier on both Internship logos."
    Assert-True ($about.Contains('class="internship-logo internship-logo--institute"')) "Yangtze institute logo modifier is missing."
    Assert-True ($about.Contains('class="internship-logo internship-logo--evolvent"')) "Evolvent logo modifier is missing."
    Assert-True (-not [regex]::IsMatch($about, '\[[^\]]+\]\(\)')) "Found an empty Markdown link."
    Assert-True (-not $about.Contains('](https://github.com)')) "Found a placeholder GitHub homepage link."

    $expectedPaperLinks = @(
        '[SCOPE-Router: Cost-Aware Open-Set VLM Routing for Execution-Oriented Tasks](https://arxiv.org/abs/2608.12127)',
        '[The Trinity: Capability-Driven Recursive Self-Improvement for Multimodal Agents](https://arxiv.org/abs/2610.36077)',
        '[Can Pruning Improve Reasoning? Revisiting Long-CoT Compression with Capability in Mind for Better Reasoning](https://arxiv.org/abs/2505.14582)',
        '[Cultural Palette: Pluralising Culture Alignment via Multi-agent Palette](https://arxiv.org/abs/2412.11167)',
        '[EarthVerse: Benchmarking Scientific Agents Across Dynamic Earth Systems and Natural Hazards](https://arxiv.org/abs/2608.23525)',
        '[Augur: Modeling Covariate Causal Associations in Time Series via Large Language Models](https://arxiv.org/abs/2510.07858)',
        '[Causal Learning Meet Covariates: Empowering Lightweight and Effective Nationwide Air Quality Forecasting](https://doi.org/10.24963/ijcai.2025/353)',
        '[MADGCN: A Meteorology-Aware Spatio-Temporal Graph Convolution Network for Long-term Air Pollution Forecasting](https://doi.org/10.1109/TKDE.2026.3692204)',
        '[Draw with Thought: Unleashing Multimodal Reasoning for Scientific Diagram Generation](https://arxiv.org/abs/2504.09479)',
        '[Breaking through tropical cyclone intensity prediction: a foundation model Prithvi-TC](https://doi.org/10.1007/s11704-025-41268-6)',
        '[PaperX: A Unified Framework for Multimodal Academic Presentation Generation with Scholar DAG](https://arxiv.org/abs/2602.03866)',
        '[Breaking the Regional Barrier: Inductive Semantic Topology Learning for Worldwide Air Quality Forecasting](https://arxiv.org/abs/2601.21899)',
        '[DropoutTS: Sample-Adaptive Dropout for Robust Time Series Forecasting](https://arxiv.org/abs/2601.21726)',
        '[ReflectDiffu: Reflect between Emotion-intent Contagion and Mimicry for Empathetic Response Generation via a RL-Diffusion Framework](https://aclanthology.org/2025.acl-long.1235/)',
        '[Kardia-R1: Unleashing LLMs to Reason toward Understanding and Empathy for Emotional Support via Rubric-as-Judge Reinforcement Learning](https://arxiv.org/abs/2512.01282)',
        '[Affordance-R1: Reinforcement Learning for Generalizable Affordance Reasoning in Multimodal Large Language Model](https://arxiv.org/abs/2508.06206)',
        '[Rationale-Grounded In-Context Learning for Time Series Reasoning with Multimodal Large Language Models](https://arxiv.org/abs/2601.02968)'
    )
    foreach ($paperLink in $expectedPaperLinks) {
        Assert-True ($about.Contains($paperLink)) "Missing verified paper link: $paperLink"
    }

    $expectedPeopleLinks = @(
        '[Binwu Wang](https://continualgoing.github.io/)',
        '[Yuxuan Liang](https://yuxuanliang.com/)',
        '[Jiahao Yuan](https://jhcircle.github.io/)',
        '[Yu Zhang](https://engineering.tamu.edu/cse/profiles/zhang-yu.html)',
        '[Jinhua Zhao](https://dusp.mit.edu/people/jinhua-zhao)',
        '[Dingyi Zhuang](https://mobility.mit.edu/people/dingyi-zhuang/)',
        '<a href="https://mingjin.dev/">Ming Jin</a>',
        '<a href="https://shiruipan.github.io/">Shirui Pan</a>'
    )
    foreach ($peopleLink in $expectedPeopleLinks) {
        Assert-True ($about.Contains($peopleLink)) "Missing verified person homepage: $peopleLink"
    }

    Assert-True (([regex]::Matches($about, 'class="research-experience-item"')).Count -eq 6) "Expected six Research Experience rows."
    Assert-True (([regex]::Matches($about, 'class="research-experience-logo')).Count -eq 6) "Expected six large Research Experience logos."
    Assert-True ($about.Contains('href="https://di.ustc.edu.cn/main.htm" aria-label="Data Intelligence Lab website"><img src=''images/ustc.png'' alt="University of Science and Technology of China logo"')) "Data Intelligence Lab row must link its USTC crest to the laboratory website."
    Assert-True ($about.Contains('href="https://www.citymind.top/" aria-label="CityMind Lab website"><img src=''images/Hong_Kong_University_of_Science_and_Technology-Logo.wine.svg'' alt="Hong Kong University of Science and Technology logo"')) "CityMind row must link its HKUST school logo to the laboratory website."
    Assert-True ($about.Contains('href="https://trust-agi.github.io/" aria-label="TrustAGI Lab website"><img src=''images/Griffith_University_Logo_Variant_2022.svg'' alt="Griffith University logo"')) "TrustAGI row must link its Griffith logo to the laboratory website."
    Assert-True ($about.Contains('href="https://mobility.mit.edu/" aria-label="MIT JTL Urban Mobility Lab website"><img src=''images/MIT.png'' alt="Massachusetts Institute of Technology logo"')) "MIT row must link its MIT logo to the laboratory website."
    $equalContributionPrefixes = @(
        'Jiaming Ma†, **Zhiqing Cui†**, Binwu Wang',
        '**Zhiqing Cui†**, Binwu Wang†, Guanjun Wang',
        'Tao Yu†, Yifei Qu†, **Zhiqing Cui†** (Project Leader), Pengfei Zhou',
        'Tao Yu†, Minghui Zhang†, **Zhiqing Cui†** (Project Leader), Hao Wang'
    )
    foreach ($prefix in $equalContributionPrefixes) {
        Assert-True ($about.Contains($prefix)) "Missing standardized equal-contribution author line: $prefix"
    }
    Assert-True (([regex]::Matches($about, [regex]::Escape('† Equal contribution'))).Count -eq 4) "Expected four equal-contribution notes."
    Assert-True (([regex]::Matches($about, [regex]::Escape('(Project Leader)'))).Count -eq 2) "Expected exactly two Project Leader labels."
    Assert-True (-not $about.Contains('<sup>*</sup> Equal contribution')) "Found the former asterisk equal-contribution note."
    Assert-True (-not $about.Contains('<sup>*</sup>')) "Found the former superscript asterisk author notation."
    Assert-True (([regex]::Matches($about, 'class="news-scroll"')).Count -eq 1) "Expected exactly one News scroll viewport."
    Assert-True ($about.Contains('data-news-scroll')) "News viewport is missing its behavior hook."
    Assert-True ($about.Contains('tabindex="0"')) "News viewport is not keyboard focusable."
    Assert-True ($about.Contains('aria-label="Latest news"')) "News viewport is missing its accessible label."
    Assert-True ($about.Contains('*2026.08*: &nbsp;🎉🎉 My paper "EarthVerse" was published on arXiv. This work was completed during my research assistantship at MIT. Many thanks to Dingyi and Yihong!')) "EarthVerse MIT RA news item is missing."
    Assert-True ($about.Contains('class=''paper-box-image paper-box-image--earthverse''')) "EarthVerse image container is missing its size modifier."
    Assert-True ($about.Contains('<span class="publication-highlight">✦ Initial Review Score · Top 0.6%</span>')) "Augur initial-review highlight is missing."
    Assert-True ($about.Contains('*2025.10*: Full Scholarship, AAAI-26 Undergraduate Consortium (UC) (USD 2,500).')) "AAAI UC scholarship amount is missing."
    Assert-True ($about.Contains('I am a fourth-year undergraduate student (2023-2027)')) "About Me must identify Zhiqing Cui as a fourth-year undergraduate student."
    Assert-True (-not $about.Contains('I am a third-year undergraduate student')) "The outdated third-year description must be removed."
    Assert-True ($about.Contains('*2026.03*: Excellent Conclusion (National Level), National Undergraduate Innovation and Entrepreneurship Training Program project on AI for Science (AI4S) (approx. USD 800 funding).')) "National innovation project funding amount is missing."
    Assert-True ($about.Contains('*2026.06*: Full Scholarship, ACL Diversity and Inclusion Subsidy (USD 1,800).')) "ACL D&I subsidy amount is missing."
    Assert-True ($about.Contains('*2026.06*: Full Scholarship, KDD-26 Undergraduate Consortium (UC) (USD 1,500).')) "KDD UC scholarship amount is missing."
    Assert-True ($about.Contains('**Journal Reviewer**: Neurocomputing; IEEE Transactions on Neural Networks and Learning Systems (TNNLS); npj Artificial Intelligence; IEEE Journal of Biomedical and Health Informatics (JBHI); IEEE Transactions on Audio, Speech and Language Processing (TASLPRO)')) "Journal reviewer names are not fully expanded."
    Assert-True ($about.Contains('**Conference Reviewer**: Annual Meeting of the Association for Computational Linguistics (ACL); International Joint Conference on Artificial Intelligence (IJCAI); International Conference on Machine Learning (ICML); Conference on Neural Information Processing Systems (NeurIPS); AAAI Conference on Artificial Intelligence (AAAI)')) "Conference reviewer names are not fully expanded."
    Assert-True ($visitorMap.Contains('class="visitor-map-frame"')) "Visitor map is missing its responsive size wrapper."
    Assert-True ($visitorMap.Contains('width: min(86%, 680px);')) "Visitor map desktop width must be capped at 680px."
    Assert-True ($visitorMap.Contains('width: 94%;')) "Visitor map must retain a readable mobile width."
    Assert-True ($visitorMap.Contains('<span>Total Pageviews</span>')) "Visitor map must use the original English cumulative pageview label."
    Assert-True (-not $visitorMap.Contains('/ 总浏览量')) "Visitor map must not append a Chinese translation to the pageview label."
    Assert-True ($visitorMap.Contains('&t=n')) "MapMyVisitors monthly counter must be hidden when the cumulative counter is shown."
    Assert-True (Test-Path -LiteralPath (Join-Path $repoRoot "_data/visitor_stats.yml")) "Visitor statistics data file is missing."
    Assert-True (Test-Path -LiteralPath (Join-Path $repoRoot "scripts/update_visitor_stats.py")) "Visitor statistics updater is missing."
    Assert-LocalImageReferences $about $repoRoot
}

if ($Check -in @("Styles", "All")) {
    foreach ($selector in @('.publication-section', '.publication-summary', '.publication-count', '.badge--accepted', '.badge--preprint')) {
        Assert-True ($scss.Contains($selector)) "Missing style selector: $selector"
    }
    Assert-True ($scss.Contains('focus-visible')) "Missing keyboard focus styling."
    Assert-True ($scss.Contains('grid-template-columns')) "Missing desktop publication grid."
    Assert-True ($scss.Contains('overflow-wrap: anywhere')) "Missing narrow-screen overflow protection."
    Assert-True ($scss.Contains('#1d4ed8')) "Missing accepted-paper blue."
    Assert-True ($scss.Contains('#b45309')) "Missing preprint amber."
    Assert-True ($scss.Contains('@media (max-width: 480px)')) "Missing narrow-mobile breakpoint."
    foreach ($internshipStyle in @('.internship-list', '.internship-item', '.internship-logo', '.internship-logo--evolvent', '250px', '90px', '210px', '76px', 'object-fit: contain', 'overflow: hidden')) {
        Assert-True ($scss.Contains($internshipStyle)) "Missing Internship style rule: $internshipStyle"
    }
    foreach ($newsStyle in @('.news-scroll', 'max-height: 14rem', 'overflow-y: auto', 'overscroll-behavior: contain', 'scroll-behavior: smooth', 'prefers-reduced-motion: reduce', 'max-height: 11rem')) {
        Assert-True ($scss.Contains($newsStyle)) "Missing News style rule: $newsStyle"
    }
    foreach ($landscapeStyle in @('.paper-box-image--landscape', 'aspect-ratio: 16 / 9', 'object-fit: cover', 'object-position: top')) {
        Assert-True ($scss.Contains($landscapeStyle)) "Missing landscape paper-image style rule: $landscapeStyle"
    }
    foreach ($earthverseStyle in @('.paper-box-image--earthverse', 'width: 92%', 'margin: 0 auto')) {
        Assert-True ($scss.Contains($earthverseStyle)) "Missing EarthVerse image style rule: $earthverseStyle"
    }
    foreach ($highlightStyle in @('.publication-highlight', 'color: #5f87aa', 'border: 1px solid rgba(95, 135, 170, 0.35)')) {
        Assert-True ($scss.Contains($highlightStyle)) "Missing publication highlight style rule: $highlightStyle"
    }
    foreach ($researchStyle in @('.research-experience-list', '.research-experience-item', '.research-experience-logo', 'grid-template-columns: 220px minmax(0, 1fr)', 'width: 220px', 'height: 90px', 'width: 210px', 'height: 76px')) {
        Assert-True ($scss.Contains($researchStyle)) "Missing Research Experience style rule: $researchStyle"
    }
}

if ($Check -in @("Behavior", "All")) {
    Assert-True (Test-Path -LiteralPath $newsScriptPath -PathType Leaf) "Missing News behavior script."
    Assert-True ($scriptsInclude.Contains('<script src="assets/js/news-scroll.js" defer></script>')) "News behavior script is not loaded by the site."
    foreach ($token in @('data-news-scroll', '4000', '8000', 'prefers-reduced-motion: reduce', 'mouseenter', 'focusin', 'wheel', 'pointerdown', 'scrollTo')) {
        Assert-True ($newsScript.Contains($token)) "Missing News behavior token: $token"
    }
}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Host "FAIL: $_" -ForegroundColor Red }
    exit 1
}

Write-Output "Publication validation passed ($Check)."
