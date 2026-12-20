<script>
	// Custom layout: Bahn Pulse logo and GitHub link on top of Evidence's default layout,
	// plus site-wide link-preview tags (LinkedIn needs an absolute og:image URL).
	import '@evidence-dev/tailwind/fonts.css';
	import '../app.css';
	import { EvidenceDefaultLayout } from '@evidence-dev/core-components';
	import { addBasePath } from '@evidence-dev/sdk/utils/svelte';
	export let data;

	const siteUrl = 'https://mikailtipi.github.io/bahn-pulse/';
	const description =
		"How good is Deutsche Bahn's own delay forecast? Every forecast version for all ~5,400 German stations, in a bitemporal data warehouse on AWS.";
</script>

<svelte:head>
	<meta property="og:type" content="website" />
	<meta property="og:site_name" content="Bahn Pulse" />
	<meta property="og:url" content={siteUrl} />
	<meta property="og:image" content={`${siteUrl}og-image.png`} />
	<meta property="og:image:width" content="1200" />
	<meta property="og:image:height" content="630" />
	<meta property="og:description" content={description} />
	<meta name="description" content={description} />
	<meta name="twitter:image" content={`${siteUrl}og-image.png`} />
</svelte:head>

<EvidenceDefaultLayout
	{data}
	logo={addBasePath('/logo.svg')}
	githubRepo="https://github.com/mikailtipi/bahn-pulse"
	homePageName="Overview"
>
	<slot slot="content" />
</EvidenceDefaultLayout>
