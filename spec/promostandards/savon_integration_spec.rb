require "support/fixture_server"

# These tests send real SOAP requests to a local server and let Savon build the request and parse the response.
# The other tests in this repository replace Savon with doubles, so they cannot find a change in Savon, Nori, or Gyoku.
# If an update of one of those gems changes the request XML or the type of a parsed value, a test here must fail.
RSpec.describe "PromoStandards::Client with the real Savon stack" do
  before(:all) { @server = FixtureServer.new }
  after(:all) { @server.stop }
  before { @server.reset }

  let(:server) { @server }

  def client(product: "http://127.0.0.1:1/unused", media: nil, pricing: nil)
    PromoStandards::Client.new(
      access_id: "user<&>",
      password: "p@ss \"word\" é",
      product_data_service_url: product,
      media_content_service_url: media,
      product_pricing_and_configuration_service_url: pricing
    )
  end

  describe "the request" do
    it "builds the same SOAP envelope for getProduct" do
      client(product: server.url("product_v1.xml")).get_product_data("0042")

      expect(server.requests.size).to eq 1
      expect(server.requests.first.body).to eq(
        '<?xml version="1.0" encoding="UTF-8"?>' \
        '<soapenv:Envelope xmlns:xsd="http://www.w3.org/2001/XMLSchema" ' \
        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" ' \
        'xmlns:ns="http://www.promostandards.org/WSDL/ProductDataService/1.0.0/" ' \
        'xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" ' \
        'xmlns:shar="http://www.promostandards.org/WSDL/ProductDataService/1.0.0/SharedObjects/">' \
        "<soapenv:Body><ns:GetProductRequest>" \
        "<shar:wsVersion>1.0.0</shar:wsVersion>" \
        "<shar:id>user&lt;&amp;&gt;</shar:id>" \
        "<shar:password>p@ss &quot;word&quot; é</shar:password>" \
        "<shar:localizationCountry>US</shar:localizationCountry>" \
        "<shar:localizationLanguage>en</shar:localizationLanguage>" \
        "<shar:productId>0042</shar:productId>" \
        "</ns:GetProductRequest></soapenv:Body></soapenv:Envelope>"
      )
    end

    it "sends the SOAPAction and the content type that the suppliers expect" do
      client(product: server.url("product_v1.xml")).get_product_data("0042")

      headers = server.requests.first.headers
      expect(headers["soapaction"]).to eq '"getProduct"'
      expect(headers["content-type"]).to eq "text/xml;charset=UTF-8"
      expect(headers["content-length"]).to eq server.requests.first.body.bytesize.to_s
    end

    it "uses the namespaces of the media service" do
      client(media: server.url("media.xml")).get_primary_image("00123")

      body = server.requests.first.body
      expect(body).to include 'xmlns:ns="http://www.promostandards.org/WSDL/MediaService/1.0.0/"'
      expect(body).to include 'xmlns:shar="http://www.promostandards.org/WSDL/MediaService/1.0.0/SharedObjects/"'
      expect(body).to include "<ns:GetMediaContentRequest><shar:wsVersion>1.1.0</shar:wsVersion>"
      expect(body).to include "<shar:mediaType>Image</shar:mediaType><shar:productId>00123</shar:productId>"
      expect(server.requests.first.headers["soapaction"]).to eq '"getMediaContent"'
    end

    it "uses the namespaces of the pricing service and sends the elements in sequence" do
      client(pricing: server.url("pricing.xml")).get_prices("00123", "1")

      body = server.requests.first.body
      expect(body).to include 'xmlns:ns="http://www.promostandards.org/WSDL/PricingAndConfiguration/1.0.0/"'
      expect(body).to include(
        "<ns:GetConfigurationAndPricingRequest><shar:wsVersion>1.0.0</shar:wsVersion><shar:id>user&lt;&amp;&gt;</shar:id>" \
        "<shar:password>p@ss &quot;word&quot; é</shar:password><shar:productId>00123</shar:productId>" \
        "<shar:currency>USD</shar:currency><shar:fobId>1</shar:fobId><shar:priceType>List</shar:priceType>" \
        "<shar:localizationCountry>US</shar:localizationCountry><shar:localizationLanguage>en</shar:localizationLanguage>" \
        "<shar:configurationType>Decorated</shar:configurationType></ns:GetConfigurationAndPricingRequest>"
      )
    end
  end

  describe "the parsed response" do
    it "keeps identifiers as strings, with the leading zeros" do
      ids = client(product: server.url("sellable_v1.xml")).get_sellable_product_ids

      expect(ids).to eq %w[0001 G500 18500]
      expect(ids).to all be_a(String)
    end

    it "does not change a value that looks like a number" do
      product = client(product: server.url("product_v2.xml")).get_product_data("00123")
      first, second = product[:product_part_array][:product_part]

      expect(product[:product_id]).to eq "00123"
      expect(product[:unspsc_commodity_code]).to eq "53103000"
      expect(first[:part_id]).to eq "0001234"
      expect(first[:gtin]).to eq "00012345678905"
      expect(first[:apparel_size][:custom_size]).to eq "08"
      expect(first[:dimension]).to include(depth: "1.50", height: "10", width: "08.0", weight: "5.30")
      expect(first[:nmfc_code]).to eq "49880.3"
      expect(second[:part_id]).to eq "1E5"
      expect(second[:gtin]).to eq "12345678901234567890"
      expect(second[:nmfc_code]).to eq "-0.5"
      expect(second[:color_array][:color].map { |color| color[:hex] }).to eq %w[000000 0x1A]
      [product[:product_id], first[:part_id], first[:gtin], second[:part_id]].each { |value| expect(value).to be_a(String) }
    end

    it "changes lower-case true and false to booleans, and no other spelling" do
      product = client(product: server.url("product_v2.xml")).get_product_data("00123")
      first, second = product[:product_part_array][:product_part]

      expect(product[:export]).to be true
      expect(product[:is_caution]).to be false
      expect(product[:is_closeout]).to eq "FALSE"
      expect(first[:is_closeout]).to be false
      expect(second[:is_closeout]).to be true
    end

    it "changes a date with a time to DateTime and a date without a time to Date" do
      product = client(product: server.url("product_v2.xml")).get_product_data("00123")

      expect(product[:last_change_date]).to eq DateTime.new(2025, 7, 9, 10, 17, 34.29r, "-05:00")
      expect(product[:creation_date]).to eq DateTime.new(2019, 1, 2, 3, 4, 5)
      expect(product[:effective_date]).to eq DateTime.new(2024, 1, 15)
      expect(product[:end_date]).to eq Date.new(2030, 1, 1)
      expect(product[:end_date]).not_to be_a(DateTime)
    end

    it "gives nil for an empty element and for xsi:nil" do
      product = client(product: server.url("product_v2.xml")).get_product_data("00123")

      expect(product).to include(imprint_size: nil, default_set_up_charge: nil, default_run_charge: nil)
      expect(product[:product_part_array][:product_part][1][:primary_material]).to be_nil
    end

    it "decodes entities, CDATA, and characters that are not ASCII" do
      product = client(product: server.url("product_v2.xml")).get_product_data("00123")

      expect(product[:product_name]).to eq "Heavy Cotton™ Tee & More"
      expect(product[:primary_image_url]).to eq "https://cdn.example.com/images/5000_front.jpg?v=2&size=large"
      expect(product[:description]).to eq(
        ["5.3 oz., 100% cotton", 'Seamless <b>double-needle</b> 7/8" collar & more', "   leading and trailing spaces   "].join('\n')
      )
      expect(product[:product_part_array][:product_part][1][:description]).to eq "Café Noir — Größe XL ✓"
    end

    it "gives UTF-8 text for a response in ISO-8859-1" do
      url = server.url("product_latin1.xml", content_type: "text/xml; charset=ISO-8859-1")
      product = client(product: url).get_product_data("LAT1")

      expect(product[:product_name]).to eq "Café Tee ®"
      expect(product[:product_name].encoding).to eq Encoding::UTF_8
    end

    it "reads a gzip response" do
      product = client(product: server.url("product_v1.xml", gzip: 1)).get_product_data("0042")

      expect(product[:product_id]).to eq "0042"
    end

    it "gives a hash for one element and an array for more than one element" do
      rich = client(product: server.url("product_v2.xml")).get_product_data("00123")
      single = client(product: server.url("product_v2_single_part_attrs.xml")).get_product_data("PC61")

      expect(rich[:product_part_array][:product_part]).to be_an(Array)
      expect(rich[:product_keyword_array][:product_keyword]).to eq [{keyword: "tee"}, {keyword: "t-shirt"}]
      expect(rich[:product_category_array][:product_category]).to eq(category: "T-Shirts", sub_category: "Short Sleeve")
      expect(single[:product_part_array][:product_part]).to be_a(Hash)
      expect(single[:description]).to eq "One description only"
    end

    it "removes namespace prefixes, makes snake case keys, and keeps XML attributes" do
      product = client(product: server.url("product_v2_single_part_attrs.xml")).get_product_data("PC61")
      part = product[:product_part_array][:product_part]

      expect(product.keys).to include(:product_id, :product_name, :product_brand, :last_change_date, :product_part_array)
      expect(product[:@version]).to eq "2"
      expect(part[:part_id]).to eq "123456"
      expect(part[:part_id].attributes).to eq("unit" => "each")
      expect(part[:gtin]).to be_nil
      expect(part[:dimension][:weight]).to eq ".5"
      expect(part[:color_array][:color][:color_name]).to eq "Jet-Black"
    end

    it "joins more than one description for getProduct version 1.0.0" do
      product = client(product: server.url("product_v1.xml")).get_product_data("0042")

      expect(product[:description]).to eq 'Line one\nLine two'
      expect(product[:product_part_array][:product_part][:part_id]).to eq "0042-RED-S"
    end

    it "parses the fob points" do
      many = client(pricing: server.url("fob.xml")).get_fob_points("00123")
      one = client(pricing: server.url("fob_single.xml")).get_fob_points("00123")

      expect(many.map { |fob| fob[:fob_id] }).to eq %w[1 02]
      expect(many.map { |fob| fob[:fob_postal_code] }).to eq %w[98101 07101]
      expect(many[1][:currency_supported_array][:currency_supported]).to eq [{currency: "USD"}, {currency: "CAD"}]
      expect(one).to include(fob_id: "07101", fob_postal_code: "07101", fob_city: "Newark")
      expect(one[:currency_supported_array][:currency_supported]).to eq(currency: "USD")
    end

    it "parses the prices" do
      first, second = client(pricing: server.url("pricing.xml")).get_prices("00123", "1")
      prices = first[:part_price_array][:part_price]

      expect(first).to include(part_id: "0001234", part_group: "1", ratio: "1.0", part_group_required: true, default_part: true)
      expect(first[:next_part_group]).to be_nil
      expect(prices.map { |price| price[:price] }).to eq %w[2.50 27.6 150]
      expect(prices.map { |price| price[:min_quantity] }).to eq %w[1 12 72]
      expect(prices.map { |price| price[:price_uom] }).to eq %w[EA DZ CA]
      expect(prices[0][:price_effective_date]).to eq DateTime.new(2025, 1, 1)
      expect(prices[0][:price_expiry_date]).to eq DateTime.new(2025, 12, 31, 23, 59, 59.999r)
      expect(prices[2]).not_to have_key(:price_effective_date)
      expect(second[:part_id]).to eq "1E5"
      expect(second[:part_price_array][:part_price]).to eq(min_quantity: "1", price: "0.00", price_uom: "EA")
      expect(second[:part_group_required]).to be false
    end

    it "asks for Blank prices when the supplier answers 406 for Decorated prices" do
      result = client(pricing: server.url("pricing_error_406.xml")).get_prices("00123", "1")

      expect(result).to be_nil
      expect(server.requests.size).to eq 2
      expect(server.requests[0].body).to include "<shar:configurationType>Decorated</shar:configurationType>"
      expect(server.requests[1].body).to include "<shar:configurationType>Blank</shar:configurationType>"
    end

    it "selects the primary image from the media content" do
      many = client(media: server.url("media.xml")).get_primary_image("00123")
      one = client(media: server.url("media_single.xml")).get_primary_image("00123")
      none = client(media: server.url("media_empty.xml")).get_primary_image("00123")

      expect(many).to include(url: "https://cdn.example.com/a.jpg?w=100&h=200", part_id: "0001234", height: "01800", file_size: "0", single_part: true)
      expect(many[:change_time_stamp]).to eq DateTime.new(2025, 7, 9, 10, 17, 34)
      expect(one).to include(url: "https://cdn.example.com/only.jpg", part_id: "007")
      expect(none).to be_nil
    end
  end

  describe "a response that Savon cannot use" do
    it "raises Savon::InvalidResponseError for XML that is not complete" do
      expect { client(product: server.url("truncated.xml")).get_product_data("1") }
        .to raise_error(Savon::InvalidResponseError, /Unable to parse response body.*get_product_data failed!/m)
    end

    it "raises Errno::ECONNREFUSED when the supplier does not accept the connection" do
      closed = TCPServer.new("127.0.0.1", 0)
      port = closed.addr[1]
      closed.close

      expect { client(product: "http://127.0.0.1:#{port}/x").get_product_data("1") }
        .to raise_error(Errno::ECONNREFUSED, /get_product_data failed!/)
    end
  end
end
