use strictures 2;
package JSON::Schema::Modern::Vocabulary::OpenAPI;
# vim: set ts=8 sts=2 sw=2 tw=100 et :
# ABSTRACT: Implementation of the JSON Schema OpenAPI vocabulary

our $VERSION = '0.156';

use 5.020;
use utf8;
use Moo;
use strictures 2;
use stable 0.031 'postderef';
use experimental 'signatures';
no autovivification warn => qw(fetch store exists delete);
use if "$]" >= 5.022, experimental => 're_strict';
no if "$]" >= 5.031009, feature => 'indirect';
no if "$]" >= 5.033001, feature => 'multidimensional';
no if "$]" >= 5.033006, feature => 'bareword_filehandles';
no if "$]" >= 5.041009, feature => 'smartmatch';
no feature 'switch';
use JSON::Schema::Modern::Utilities qw(assert_keyword_type annotate_self E is_type jsonp assert_core_type assert_format);
use OpenAPI::Modern::Utilities 'elem';
use namespace::clean;

with 'JSON::Schema::Modern::Vocabulary';

sub vocabulary {
  'https://spec.openapis.org/oas/3.1/vocab/base' => 'draft2020-12',
  'https://spec.openapis.org/oas/3.2/vocab/base' => 'draft2020-12',
}

sub keywords {
  qw(discriminator example externalDocs xml);
}

sub _traverse_keyword_discriminator ($class, $schema, $state) {
  return if not assert_keyword_type($state, $schema, 'object');

  my $valid = 1;

  # "the discriminator field MUST be a required field"
  $valid = E($state, 'missing required property "propertyName"')
    if not exists $schema->{discriminator}{propertyName};

  $valid = E({ %$state, _keyword_path_suffix => 'propertyName' }, 'discriminator propertyName is not a string')
    if not is_type('string', $schema->{discriminator}{propertyName});

  # defaultMapping was added in 3.2.0
  $valid = E({ %$state, _keyword_path_suffix => 'defaultMapping' }, 'discriminator defaultMapping is not a string')
    if exists $schema->{discriminator}{defaultMapping}
      and not is_type('string', $schema->{discriminator}{defaultMapping});

  if (exists $schema->{discriminator}{mapping}) {
    return if not assert_keyword_type({ %$state, _keyword_path_suffix => 'mapping' }, $schema, 'object');
    return E({ %$state, _keyword_path_suffix => 'mapping' }, 'discriminator mapping is not an object ')
      if not is_type('object', $schema->{discriminator}{mapping});

    foreach my $mapping_key (sort keys $schema->{discriminator}{mapping}->%*) {
      my $uri = $schema->{discriminator}{mapping}{$mapping_key};
      $valid = E({ %$state, _keyword_path_suffix => [ 'mapping', $mapping_key ] }, 'discriminator mapping value for "%s" is not a string', $mapping_key)
        if not is_type('string', $uri);
    }
  }

  # do our best to figure out what OAS version we're checking against
  my ($oas_version) = $state->{metaschema_uri} =~ m{/oas/(\d+\.\d+)/}a;

  foreach my $keyword (keys $schema->{discriminator}->%*) {
    next if $keyword =~ /^x-/
      or elem($keyword, [qw(propertyName mapping), ($oas_version//3.999) >= '3.2' ? 'defaultMapping' : ()]);
    $valid = E({ %$state, _keyword_path_suffix => $keyword }, 'unevaluated property is not permitted');
  }

  return $valid;
}

sub _eval_keyword_discriminator ($class, $data, $schema, $state) {
  # Note: the spec is unclear of the expected behaviour when the data instance is not an object
  return 1 if not is_type('object', $data);

  # v3.1.2 §4.8.25.1: "This property SHOULD be required in the payload schema, as the behavior when
  # the property is absent is undefined."
  # v3.2.0 §4.25.1: "The discriminating property MAY be defined as required or optional, but when
  # defined as optional the Discriminator Object MUST include a defaultMapping field that specifies
  # which schema is expected to validate the structure of the model when the discriminating property
  # is not present."
  my $discriminator_key = $schema->{discriminator}{propertyName};
  return E($state, 'missing required discriminator property "%s" and no defaultMapping present',
      $discriminator_key)
    if not exists $data->{$discriminator_key} and not exists $schema->{discriminator}{defaultMapping};

  my $discriminator_value = $data->{$discriminator_key} // $schema->{discriminator}{defaultMapping};

  if (exists $schema->{discriminator}{mapping} and exists $schema->{discriminator}{mapping}{$discriminator_value}) {
    # use 'mapping' to determine which schema to use.
    # Note that the spec uses an example that assumes that the mapping value can be appended to
    # /components/schemas/, _as well as_ being treated as a uri-reference, but this is ambiguous.
    # For now we will handle it by prepending '#/components/schemas' if it is not already a
    # fragment-only uri reference.
    my $mapping = $schema->{discriminator}{mapping}{$discriminator_value};

    return $class->eval_subschema_at_uri($data, $schema,
      { %$state, keyword => $state->{keyword}.jsonp('', 'mapping', $discriminator_value) },
      Mojo::URL->new($mapping =~ /^#/ ? $mapping : '#/components/schemas/'.$mapping)->to_abs($state->{initial_schema_uri}),
    );
  }
  elsif ($state->{document}->get_entity_at_location('/components/schemas/'.$discriminator_value) eq 'schema') {
    return $class->eval_subschema_at_uri($data, $schema, { %$state, keyword => $state->{keyword}.'/propertyName' },
      Mojo::URL->new->fragment(jsonp('/components/schemas', $discriminator_value))->to_abs($state->{initial_schema_uri}),
    );
  }
  else {
    # v3.2.0 §4.25.5, "Discriminator Property": If the discriminating value does not match an
    # implicit or explicit mapping, no schema can be determined and validation SHOULD fail.
    return E({ %$state, data_path => jsonp($state->{data_path}, $discriminator_key) },
      'invalid %s: "%s"', $discriminator_key, $discriminator_value);
  }
}

sub _traverse_keyword_example ($class, $schema, $state) {
  assert_core_type($state, $schema->{$state->{keyword}});
}

sub _traverse_keyword_externalDocs ($class, $schema, $state) {
  return if not assert_keyword_type($state, $schema, 'object');

  my $valid = 1;

  if (not exists $schema->{$state->{keyword}}{url}) {
    $valid = E($state, 'url is required');
  }
  else {
    if (not is_type('string', $schema->{$state->{keyword}}{url})) {
      $valid = E({ %$state, _keyword_path_suffix => 'url' }, 'url is not a string');
    }
    else {
      $valid = assert_format({ %$state, _keyword_path_suffix => 'url' }, 'uri-reference', $schema->{$state->{keyword}}{url});
    }
  }

  $valid = E({ %$state, _keyword_path_suffix => 'description' }, 'description is not a string')
    if exists $schema->{$state->{keyword}}{description}
      and not is_type('string', $schema->{$state->{keyword}}{description});

  foreach my $field (keys $schema->{$state->{keyword}}->%*) {
    next if $field =~ /^x-/ or elem($field, [qw(description url)]);
    $valid = E({ %$state, _keyword_path_suffix => $field }, 'property is not permitted');
  }

  return $valid;
}

sub _traverse_keyword_xml ($class, $schema, $state) {
  return if not assert_keyword_type($state, $schema, 'object');

  my $valid = 1;

  foreach my $field (qw(name namespace prefix), ($state->{oas_version}//0) >= '3.2' ? 'nodeType' : ()) {
    next if not exists $schema->{$state->{keyword}}{$field};
    if (not is_type('string', $schema->{$state->{keyword}}{$field})) {
      $valid = E({ %$state, _keyword_path_suffix => $field }, '%s is not a string', $field)
    }
    elsif ($field eq 'nodeType') {
      $valid = E({ %$state, _keyword_path_suffix => 'nodeType' }, 'value does not match allowed values')
        if not elem($schema->{$state->{keyword}}{nodeType}, [qw(element attribute text cdata none)]);
    }
  }

  foreach my $field (qw(attribute wrapped)) {
    next if not exists $schema->{$state->{keyword}}{$field};
    $valid = E({ %$state, _keyword_path_suffix => $field }, '%s is not a boolean', $field)
      if not is_type('boolean', $schema->{$state->{keyword}}{$field});

    $valid = E({ %$state, _keyword_path_suffix => $field }, 'value should not be present when nodeType is present')
      if ($state->{oas_version}//0) >= '3.2' and exists $schema->{$state->{keyword}}{nodeType};
  }

  $valid = assert_format({ %$state, _keyword_path_suffix => 'namespace' }, 'uri', $schema->{$state->{keyword}}{namespace})
    if exists $schema->{$state->{keyword}}{namespace};

  foreach my $field (keys $schema->{$state->{keyword}}->%*) {
    next if $field =~ /^x-/
      or elem($field, [qw(name namespace prefix attribute wrapped), ($state->{oas_version}//99) >= '3.2' ? 'nodeType' : ()]);
    $valid = E({ %$state, _keyword_path_suffix => $field }, 'property is not permitted');
  }

  return $valid;
}

1;
__END__

=pod

=for Pod::Coverage vocabulary keywords

=head1 DESCRIPTION

=for stopwords metaschema

Implementation of the JSON Schema "OpenAPI" vocabulary, indicated in metaschemas
with the URI C<https://spec.openapis.org/oas/3.1/vocab/base>
or C<https://spec.openapis.org/oas/3.2/vocab/base>
and formally specified in L<https://spec.openapis.org/oas/latest#schema-object>.

This vocabulary is normally made available by using the default OpenAPI metaschema
(currently L<https://spec.openapis.org/oas/3.1/schema/2026-11-05> and
L<https://spec.openapis.org/oas/3.2/schema/2026-11-12>).

=head1 SEE ALSO

=for :list
* L<Mojolicious::Plugin::OpenAPI::Modern>
* L<OpenAPI::Modern>
* L<JSON::Schema::Modern::Document::OpenAPI>
* L<JSON::Schema::Modern>
* L<https://json-schema.org>
* L<https://www.openapis.org>
* L<https://learn.openapis.org>
* L<https://spec.openapis.org/oas/latest>

=cut
